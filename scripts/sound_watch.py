#!/usr/bin/env python3
"""Emit LCARS sound events for visible file operations and lost network links.

Watch non-hidden directories under the user's home and removable mount locations.
Only create, delete, and move events count; ordinary writes and caches do not.
"""
import ctypes
import json
import os
from pathlib import Path
import select
import struct
import subprocess
import sys
import time

IN_MOVED_FROM = 0x00000040
IN_MOVED_TO = 0x00000080
IN_CREATE = 0x00000100
IN_DELETE = 0x00000200
IN_DELETE_SELF = 0x00000400
IN_MOVE_SELF = 0x00000800
IN_IGNORED = 0x00008000
IN_ISDIR = 0x40000000
WATCH_MASK = IN_MOVED_FROM | IN_MOVED_TO | IN_CREATE | IN_DELETE | IN_DELETE_SELF | IN_MOVE_SELF
EVENT = struct.Struct('iIII')


def roots():
    override = os.environ.get('LCARS_SOUND_WATCH_ROOTS')
    if override is not None:
        return [Path(value) for value in override.split(':') if value]
    user = Path.home().name
    return [Path.home(), Path('/run/media') / user, Path('/media') / user, Path('/mnt')]


def emit(name):
    print(json.dumps({'event': name}), flush=True)


def connectivity():
    try:
        value = subprocess.run(['nmcli', '-t', '-f', 'CONNECTIVITY', 'general'],
                               capture_output=True, text=True, timeout=3, check=True).stdout.strip().lower()
    except (OSError, subprocess.SubprocessError):
        return None
    if value not in ('full', 'limited', 'portal', 'none', 'unknown'):
        return None
    return value in ('full', 'limited', 'portal')


class VisibleFileWatcher:
    def __init__(self, paths):
        libc = ctypes.CDLL('libc.so.6', use_errno=True)
        libc.inotify_init1.argtypes = [ctypes.c_int]
        libc.inotify_init1.restype = ctypes.c_int
        libc.inotify_add_watch.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_uint32]
        libc.inotify_add_watch.restype = ctypes.c_int
        self.libc = libc
        self.fd = libc.inotify_init1(os.O_NONBLOCK | os.O_CLOEXEC)
        if self.fd < 0:
            raise OSError(ctypes.get_errno(), 'inotify_init1 failed')
        self.paths = paths
        self.watches = {}
        self.watched_paths = set()
        self.scan_roots()

    def add(self, path):
        name = os.fspath(path)
        if name in self.watched_paths:
            return
        wd = self.libc.inotify_add_watch(self.fd, os.fsencode(name), WATCH_MASK)
        if wd >= 0:
            self.watches[wd] = path
            self.watched_paths.add(name)

    def add_tree(self, path):
        if not path.is_dir():
            return
        for current, directories, _ in os.walk(path, topdown=True, followlinks=False):
            directories[:] = [d for d in directories if not d.startswith('.')]
            self.add(Path(current))

    def scan_roots(self):
        for path in self.paths:
            self.add_tree(path)

    def read(self):
        """Return whether any visible create/move/delete occurred."""
        changed = False
        try:
            data = os.read(self.fd, 65536)
        except BlockingIOError:
            return False
        offset = 0
        while offset + EVENT.size <= len(data):
            wd, mask, _cookie, length = EVENT.unpack_from(data, offset)
            offset += EVENT.size
            name = os.fsdecode(data[offset:offset + length].split(b'\0', 1)[0])
            offset += length
            parent = self.watches.get(wd)
            if mask & IN_IGNORED:
                old = self.watches.pop(wd, None)
                if old is not None:
                    self.watched_paths.discard(os.fspath(old))
                continue
            if parent is None:
                continue
            if mask & (IN_CREATE | IN_MOVED_TO) and mask & IN_ISDIR and name and not name.startswith('.'):
                self.add_tree(parent / name)
            if name and not name.startswith('.') and mask & WATCH_MASK:
                changed = True
        return changed


def main():
    watcher = VisibleFileWatcher(roots())
    last_transfer = 0.0
    next_network = 0.0
    next_scan = time.monotonic() + 30
    previous_connected = None
    network_enabled = os.environ.get('LCARS_SOUND_WATCH_DISABLE_NET') != '1'
    manual_alert = Path(f'/run/user/{os.getuid()}/lcars-red-alert-test')
    while True:
        if manual_alert.exists():
            try:
                manual_alert.unlink()
            except OSError:
                pass
            emit('red_alert')
        now = time.monotonic()
        if network_enabled and now >= next_network:
            connected = connectivity()
            if connected is not None:
                if previous_connected is True and connected is False:
                    emit('red_alert')
                previous_connected = connected
            next_network = now + 5
        if now >= next_scan:
            watcher.scan_roots()
            next_scan = now + 30
        timeout = min(5, max(0, next_scan - now))
        if network_enabled:
            timeout = min(timeout, max(0, next_network - now))
        ready, _, _ = select.select([watcher.fd], [], [], timeout)
        if ready and watcher.read():
            now = time.monotonic()
            if now - last_transfer >= 2.5:
                emit('transfer')
                last_transfer = now


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError) as error:
        print(f'LCARS sound watcher: {error}', file=sys.stderr)
        sys.exit(1)
