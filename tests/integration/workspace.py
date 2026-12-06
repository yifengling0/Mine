#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise workspace integration on private D-Bus and XDG paths."""
import argparse
import configparser
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import time
from urllib.parse import unquote, urlparse

import dbus
import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib


class LoginSession(dbus.service.Object):
    path = '/org/freedesktop/login1/session/mine'
    interface = 'org.freedesktop.login1.Session'

    def __init__(self, name):
        super().__init__(name, self.path)
        self.active = True

    @dbus.service.method('org.freedesktop.DBus.Properties', in_signature='ss', out_signature='v')
    def Get(self, interface, name):
        assert interface == self.interface and name == 'Active'
        return dbus.Boolean(self.active)

    @dbus.service.signal('org.freedesktop.DBus.Properties', signature='sa{sv}as')
    def PropertiesChanged(self, interface, changed, invalidated):
        pass

    def set_active(self, active):
        self.active = active
        self.PropertiesChanged(self.interface, {'Active': dbus.Boolean(active)}, [])


class Login(dbus.service.Object):
    def __init__(self, bus):
        self.name = dbus.service.BusName('org.freedesktop.login1', bus=bus, do_not_queue=True)
        super().__init__(self.name, '/org/freedesktop/login1')
        self.session = LoginSession(self.name)

    @dbus.service.method('org.freedesktop.login1.Manager', in_signature='u', out_signature='o')
    def GetSessionByPID(self, pid):
        assert int(pid) > 0
        return self.session.path

    @dbus.service.signal('org.freedesktop.login1.Manager', signature='b')
    def PrepareForSleep(self, entering):
        pass

    @dbus.service.signal('org.freedesktop.login1.Manager', signature='b')
    def PrepareForShutdown(self, entering):
        pass


class Files(dbus.service.Object):
    def __init__(self, bus):
        self.name = dbus.service.BusName('org.freedesktop.FileManager1', bus=bus, do_not_queue=True)
        super().__init__(self.name, '/org/freedesktop/FileManager1')
        self.selected = None

    @dbus.service.method('org.freedesktop.FileManager1', in_signature='ass', out_signature='')
    def ShowItems(self, uris, startup):
        self.selected = list(map(str, uris))


def fixture(mine, probe):
    DBusGMainLoop(set_as_default=True)
    bus = dbus.SessionBus()
    login, files = Login(bus), Files(bus)
    with tempfile.TemporaryDirectory(prefix='mine-workspace-') as directory:
        home = Path(directory)
        data, config = home/'data', home/'config'
        apps = data/'applications'
        apps.mkdir(parents=True)
        config.mkdir()
        (home/'tmp').mkdir()
        marker = home/'opened.json'
        handler = home/'open.py'
        handler.write_text('import json,sys\nfrom pathlib import Path\n'
                           f'Path({str(marker)!r}).write_text(json.dumps(sys.argv[1:]))\n')
        (apps/'mine-probe.desktop').write_text(
            '[Desktop Entry]\nType=Application\nName=Mine private workspace probe\n'
            f'Exec={sys.executable} {handler} %u\nNoDisplay=true\n'
            'MimeType=x-scheme-handler/mine-workspace-probe;\n')
        (config/'mimeapps.list').write_text(
            '[Default Applications]\nx-scheme-handler/mine-workspace-probe=mine-probe.desktop;\n')
        env = dict(os.environ, HOME=directory, XDG_DATA_HOME=str(data), XDG_CONFIG_HOME=str(config),
                   XDG_CACHE_HOME=str(home/'cache'), TMPDIR=str(home/'tmp'),
                   DBUS_SYSTEM_BUS_ADDRESS=os.environ['DBUS_SESSION_BUS_ADDRESS'], GIO_USE_VFS='local')
        with subprocess.Popen([mine, 'run', probe, 'desktop'], env=env, text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE) as guest:
            output, ready, sent = [], None, False
            deadline = time.monotonic()+12
            try:
                while time.monotonic() < deadline and guest.poll() is None:
                    context = GLib.MainContext.default()
                    while context.pending():
                        context.iteration(False)
                    if select.select([guest.stdout], [], [], .01)[0]:
                        line = guest.stdout.readline()
                        output.append(line)
                        if line.startswith('ready:'):
                            ready = line.strip().removeprefix('ready:')
                            send_at = time.monotonic()+.2
                        if line.strip() == 'workspace:session-inactive':
                            login.session.set_active(True)
                    if ready and not sent and time.monotonic() >= send_at:
                        login.PrepareForSleep(True)
                        login.PrepareForSleep(False)
                        login.PrepareForShutdown(True)
                        login.session.set_active(False)
                        sent = True
                if guest.poll() is None:
                    raise RuntimeError('workspace probe timed out')
                out, err = guest.communicate(timeout=2)
                output.append(out)
                assert guest.returncode == 0 and 'workspace:volume' in ''.join(output), (output, err)
                assert ready and files.selected == [ready], (ready, files.selected)
                while not marker.exists() and time.monotonic() < deadline:
                    time.sleep(.01)
                assert json.loads(marker.read_text()) == ['mine-workspace-probe:///media']
                trashed = list((data/'Trash/files').glob('trash.txt*'))
                assert len(trashed) == 1 and trashed[0].read_text() == 'Trash probe\n'
                entries = list((data/'Trash/info').glob('trash.txt*.trashinfo'))
                assert len(entries) == 1
                info = configparser.ConfigParser(interpolation=None)
                info.read(entries[0])
                original = Path(unquote(info['Trash Info']['Path']))
                assert original == Path(unquote(urlparse(ready).path)).parent/'trash.txt'
            finally:
                if guest.poll() is None:
                    guest.kill()
                    guest.wait()
    print('workspace:icons power and session notifications file-manager selection URI handler and reversible trash passed on private bus')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--mine', type=Path, required=True)
    parser.add_argument('--probe', type=Path, required=True)
    parser.add_argument('--private-bus', action='store_true', help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.private_bus:
        fixture(args.mine.resolve(), args.probe.resolve())
    else:
        subprocess.run(['dbus-run-session', '--', sys.executable, __file__, *sys.argv[1:], '--private-bus'], check=True)
