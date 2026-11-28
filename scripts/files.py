#!/usr/bin/env python3
"""File browser service; one JSON request per line."""
import concurrent.futures
import ctypes
import datetime
import errno
import json
import mimetypes
import os
from pathlib import Path
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import threading

MAX_ENTRIES = 10000
MAX_TEXT = 65536
output_lock = threading.Lock()
mimetypes.add_type("text/x-qml", ".qml")
TRASH_ROOT = "trash:///"


def location(value):
    if isinstance(value, str) and value.startswith(TRASH_ROOT):
        return value
    return Path(os.path.abspath(os.path.expanduser(value or "~")))


def listing(path, hidden=False):
    if path == TRASH_ROOT:
        return trash_listing()
    if isinstance(path, str):
        raise ValueError("Open Trash from its main folder.")
    entries = []
    truncated = False
    with os.scandir(path) as scan:
        for item in scan:
            if not hidden and item.name.startswith("."):
                continue
            if len(entries) == MAX_ENTRIES:
                truncated = True
                break
            entries.append({"name": item.name, "path": item.path,
                            "directory": item.is_dir(), "symlink": item.is_symlink()})
    entries.sort(key=lambda entry: (not entry["directory"], entry["name"].casefold()))
    return {"entries": entries, "truncated": truncated}


def trash_listing():
    from gi.repository import Gio

    folder = Gio.File.new_for_uri(TRASH_ROOT)
    entries = []
    enumerator = folder.enumerate_children("standard::name,standard::display-name,standard::type",
                                            Gio.FileQueryInfoFlags.NONE, None)
    try:
        while len(entries) < MAX_ENTRIES:
            info = enumerator.next_file(None)
            if info is None:
                break
            entries.append({"name": info.get_display_name(),
                            "path": folder.get_child(info.get_name()).get_uri(),
                            "directory": False,
                            "trashedDirectory": info.get_file_type() == Gio.FileType.DIRECTORY,
                            "symlink": False})
    finally:
        enumerator.close(None)
    entries.sort(key=lambda entry: entry["name"].casefold())
    return {"entries": entries, "truncated": len(entries) == MAX_ENTRIES}


def trash_preview(path):
    from gi.repository import Gio

    if path == TRASH_ROOT or not path.startswith(TRASH_ROOT):
        raise ValueError("Select an item in Trash to restore.")
    info = Gio.File.new_for_uri(path).query_info(
        "standard::display-name,standard::type,trash::orig-path,trash::deletion-date",
        Gio.FileQueryInfoFlags.NONE, None)
    return {"name": info.get_display_name(), "kind": "trash",
            "directory": info.get_file_type() == Gio.FileType.DIRECTORY,
            "original": info.get_attribute_as_string("trash::orig-path") or "",
            "deleted": info.get_attribute_as_string("trash::deletion-date") or ""}


def restore_entry(path):
    if not isinstance(path, str) or not path.startswith(TRASH_ROOT) or path == TRASH_ROOT:
        raise ValueError("Select an item in Trash to restore.")
    original = trash_preview(path)["original"]
    result = subprocess.run(["gio", "trash", "--restore", path],
                            capture_output=True, text=True, timeout=30, check=False)
    if result.returncode:
        raise ValueError(result.stderr.strip()[:240] or "Could not restore this item.")
    return {"restoredPath": original}


def rename_entry(path, requested_name):
    if isinstance(path, str):
        raise ValueError("Restore this item before renaming it.")
    name = requested_name.strip() if isinstance(requested_name, str) else ""
    if not name or name in (".", "..") or "/" in name or "\0" in name:
        raise ValueError("Enter a valid file or folder name.")
    if path == Path("/") or not os.path.lexists(path):
        raise ValueError("This file or folder is no longer available.")
    target = path.with_name(name)
    if target == path:
        return {"newPath": str(path)}
    # Linux renameat2 avoids replacing an item created after the list loaded.
    libc = ctypes.CDLL(None, use_errno=True)
    renameat2 = libc.renameat2
    renameat2.argtypes = (ctypes.c_int, ctypes.c_char_p, ctypes.c_int,
                          ctypes.c_char_p, ctypes.c_uint)
    renameat2.restype = ctypes.c_int
    if renameat2(-100, os.fsencode(path), -100, os.fsencode(target), 1) != 0:
        code = ctypes.get_errno()
        if code == errno.EEXIST:
            raise ValueError("A file or folder with that name already exists.")
        raise OSError(code, os.strerror(code), str(path))
    return {"newPath": str(target)}


def trash_entry(path):
    if isinstance(path, str):
        raise ValueError("This item is already in Trash.")
    if path == Path("/") or not os.path.lexists(path):
        raise ValueError("This file or folder is no longer available.")
    result = subprocess.run(["gio", "trash", "--", str(path)],
                            capture_output=True, text=True, timeout=30, check=False)
    if result.returncode:
        raise ValueError(result.stderr.strip()[:240] or "Could not move this item to Trash.")
    return {"trashed": True}


def run(args, timeout=8):
    result = subprocess.run(args, capture_output=True, timeout=timeout, check=False)
    if result.returncode:
        raise ValueError("Preview could not be generated for this file.")
    return result.stdout


def preview(path, cache, request_id, page=1):
    if isinstance(path, str):
        return trash_preview(path)
    # Retain a few recent thumbnails so a long browsing session stays bounded.
    cached = sorted(Path(cache).iterdir(), key=lambda item: item.stat().st_mtime)
    for old in cached[:-12]:
        old.unlink(missing_ok=True)
    info = path.stat()
    mime = mimetypes.guess_type(str(path))[0] or "application/octet-stream"
    result = {"name": path.name or "/", "url": path.as_uri(), "mime": mime,
              "size": info.st_size, "modified": datetime.datetime.fromtimestamp(
                  info.st_mtime).strftime("%Y-%m-%d %H:%M"),
              "permissions": stat.filemode(info.st_mode), "kind": "other"}
    if stat.S_ISDIR(info.st_mode):
        result.update(kind="directory", message="Select a folder in the next column to continue.")
        return result
    if not stat.S_ISREG(info.st_mode):
        result["message"] = "This special file has no inline preview."
        return result
    if mime.startswith("image/"):
        result["kind"] = "image"
    elif mime == "application/pdf":
        result.update(kind="pdf", page=max(1, int(page)), pages=1)
        if not shutil.which("pdftoppm") or not shutil.which("pdfinfo"):
            result["message"] = "PDF preview requires pdftoppm and pdfinfo (Poppler)."
            return result
        if info.st_size > 100 * 1024 * 1024:
            result["message"] = "Inline PDF preview is limited to 100 MiB."
            return result
        metadata = run(["pdfinfo", str(path)]).decode("utf-8", "replace")
        for line in metadata.splitlines():
            if line.startswith("Pages:"):
                result["pages"] = int(line.split(":", 1)[1])
        result["page"] = min(result["page"], result["pages"])
        prefix = str(Path(cache) / str(request_id))
        run(["pdftoppm", "-f", str(result["page"]), "-singlefile", "-scale-to", "1200",
             "-png", str(path), prefix])
        result["image"] = Path(prefix + ".png").as_uri()
    elif mime.startswith(("video/", "audio/")):
        result["kind"] = mime.split("/")[0]
        if shutil.which("ffprobe"):
            try:
                data = json.loads(run(["ffprobe", "-v", "error", "-show_format", "-show_streams",
                                       "-of", "json", str(path)]))
                result["duration"] = float(data.get("format", {}).get("duration", 0))
                video = next((s for s in data.get("streams", []) if s["codec_type"] == "video"), {})
                if "width" in video:
                    result["dimensions"] = f'{video["width"]} × {video["height"]}'
            except (ValueError, subprocess.TimeoutExpired):
                pass
        if result["kind"] == "video" and shutil.which("ffmpeg"):
            image = Path(cache) / f"{request_id}.jpg"
            try:
                run(["ffmpeg", "-v", "error", "-nostdin", "-i", str(path), "-frames:v", "1",
                     "-vf", "scale=960:540:force_original_aspect_ratio=decrease", "-y", str(image)])
                result["image"] = image.as_uri()
            except (ValueError, subprocess.TimeoutExpired):
                result["message"] = "Thumbnail unavailable. Use Play to preview this video."
    else:
        # A file may change between stat and open. Nonblocking open plus fstat
        # prevents a replaced FIFO or device from hanging the preview worker.
        descriptor = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
        with os.fdopen(descriptor, "rb") as file:
            if not stat.S_ISREG(os.fstat(file.fileno()).st_mode):
                result["message"] = "This special file has no inline preview."
                return result
            raw = file.read(MAX_TEXT + 1)
        if b"\0" in raw:
            result["message"] = "No inline preview for this binary format."
        else:
            try:
                text = raw[:MAX_TEXT].decode("utf-8")
            except UnicodeDecodeError:
                # A multibyte character can straddle the bounded read.
                text = raw[:MAX_TEXT].decode("utf-8", "replace")
            result.update(kind="markdown" if path.suffix.lower() in (".md", ".markdown") else "text",
                          text=text, truncated=len(raw) > MAX_TEXT)
    return result


def handle(request, cache):
    result = {"id": request.get("id"), "op": request.get("op"), "home": str(Path.home())}
    try:
        path = location(request.get("path", ""))
        result["path"] = str(path)
        if request["op"] == "list":
            result.update(listing(path, request.get("hidden", False)))
        elif request["op"] == "preview":
            result.update(preview(path, cache, request["id"], request.get("page", 1)))
        elif request["op"] == "rename":
            result.update(rename_entry(path, request.get("name")))
        elif request["op"] == "trash":
            result.update(trash_entry(path))
        elif request["op"] == "restore":
            result.update(restore_entry(path))
        else:
            raise ValueError("Unknown file request.")
    except (OSError, ValueError, KeyError, subprocess.TimeoutExpired) as error:
        result["error"] = str(error)
    except Exception as error:
        # Gio raises GLib.Error for unavailable Trash mounts and restore conflicts.
        result["error"] = str(error)
    with output_lock:
        print(json.dumps(result, ensure_ascii=True), flush=True)


def main():
    # Quickshell terminates children when the view closes; unwind the cache too.
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    with tempfile.TemporaryDirectory(prefix="lcars-files-") as cache:
        # Directory reads stay responsive while a separate worker renders previews.
        with concurrent.futures.ThreadPoolExecutor(max_workers=1) as directories, \
                concurrent.futures.ThreadPoolExecutor(max_workers=1) as previews:
            pending_preview = None
            for line in sys.stdin:
                try:
                    request = json.loads(line)
                    if not isinstance(request, dict):
                        continue
                except ValueError:
                    continue
                worker = previews if request.get("op") == "preview" else directories
                if worker is previews:
                    # Keep only the newest pending selection while a render finishes.
                    if pending_preview is not None:
                        pending_preview.cancel()
                    pending_preview = worker.submit(handle, request, cache)
                else:
                    worker.submit(handle, request, cache)


if __name__ == "__main__":
    main()
