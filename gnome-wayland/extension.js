import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Meta from 'gi://Meta';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

const BUS_NAME = 'org.illumina.WindowManager';
const OBJECT_PATH = '/org/illumina/WindowManager';
const PROTOCOL_VERSION = 5;

const INTERFACE_XML = `
<node>
  <interface name="org.illumina.WindowManager">
    <method name="GetProtocolVersion">
      <arg type="u" direction="out"/>
    </method>
    <method name="GetDisplays">
      <arg type="s" direction="out"/>
    </method>
    <method name="GetLastError">
      <arg type="s" direction="out"/>
    </method>
    <method name="MoveWindow">
      <arg type="s" direction="in" name="title"/>
      <arg type="b" direction="in" name="prefixMatch"/>
      <arg type="i" direction="in" name="x"/>
      <arg type="i" direction="in" name="y"/>
      <arg type="i" direction="in" name="width"/>
      <arg type="i" direction="in" name="height"/>
      <arg type="i" direction="in" name="tolerancePx"/>
      <arg type="u" direction="out"/>
    </method>
    <method name="SetTaskbarHidden">
      <arg type="s" direction="in" name="title"/>
      <arg type="b" direction="in" name="prefixMatch"/>
      <arg type="b" direction="in" name="hidden"/>
      <arg type="u" direction="out"/>
    </method>
    <method name="SetMinimized">
      <arg type="s" direction="in" name="title"/>
      <arg type="b" direction="in" name="prefixMatch"/>
      <arg type="b" direction="in" name="minimized"/>
      <arg type="u" direction="out"/>
    </method>
    <method name="WindowExists">
      <arg type="s" direction="in" name="title"/>
      <arg type="b" direction="in" name="prefixMatch"/>
      <arg type="u" direction="out"/>
    </method>
    <method name="SetFullscreen">
      <arg type="s" direction="in" name="title"/>
      <arg type="b" direction="in" name="prefixMatch"/>
      <arg type="i" direction="in" name="x"/>
      <arg type="i" direction="in" name="y"/>
      <arg type="i" direction="in" name="width"/>
      <arg type="i" direction="in" name="height"/>
      <arg type="u" direction="out"/>
    </method>
  </interface>
</node>`;

export default class IlluminaWindowManagerExtension extends Extension {
    enable() {
        this._lastError = '';
        this._exported = Gio.DBusExportedObject.wrapJSObject(INTERFACE_XML, this);
        this._exported.export(Gio.DBus.session, OBJECT_PATH);
        this._ownerId = Gio.bus_own_name_on_connection(
            Gio.DBus.session,
            BUS_NAME,
            Gio.BusNameOwnerFlags.NONE,
            null,
            null);
    }

    disable() {
        if (this._ownerId) {
            Gio.bus_unown_name(this._ownerId);
            this._ownerId = null;
        }
        if (this._exported) {
            this._exported.unexport();
            this._exported = null;
        }
    }

    GetProtocolVersion() {
        return PROTOCOL_VERSION;
    }

    GetLastError() {
        return GLib.base64_encode(new TextEncoder().encode(this._lastError || ''));
    }

    GetDisplays() {
        const display = global.display;
        const primary = display.get_primary_monitor();
        const workspace = display.get_workspace_manager().get_active_workspace();
        const displays = [];

        for (let index = 0; index < display.get_n_monitors(); index++) {
            const rect = display.get_monitor_geometry(index);
            const work = workspace.get_work_area_for_monitor(index);
            displays.push({
                X: rect.x,
                Y: rect.y,
                Width: rect.width,
                Height: rect.height,
                WorkX: work.x,
                WorkY: work.y,
                WorkWidth: work.width,
                WorkHeight: work.height,
                IsPrimary: index === primary,
            });
        }

        const json = JSON.stringify(displays);
        return GLib.base64_encode(new TextEncoder().encode(json));
    }

    MoveWindow(title, prefixMatch, x, y, width, height, tolerancePx) {
        this._lastError = '';
        if (!this._validRequest(title, x, y, width, height, tolerancePx)) {
            this._lastError = `Invalid request: ${title} ${x},${y} ${width}x${height}, tolerance ${tolerancePx}`;
            return 2;
        }

        try {
            const window = this._findWindow(title, prefixMatch);
            if (!window)
                return 1;
            if (window.minimized)
                return 0;

            if (window.is_fullscreen()) {
                const monitor = this._monitorForRect(x, y, width, height);
                if (monitor < 0 && title === 'Illumina — CG') {
                    // No dedicated CG output: park behind the Left Wall on
                    // the first non-primary output, never minimized. Fall
                    // back to the primary only on a single-monitor PC.
                    const primary = global.display.get_primary_monitor();
                    let parkingMonitor = primary;
                    for (let index = 0; index < global.display.get_n_monitors(); index++) {
                        if (index !== primary) {
                            parkingMonitor = index;
                            break;
                        }
                    }
                    window.move_to_monitor(parkingMonitor);
                    window.lower();
                    return 0;
                }
                if (monitor < 0) {
                    this._lastError = `No monitor contains target ${x},${y} ${width}x${height}`;
                    return 2;
                }
                window.move_to_monitor(monitor);
                return 0;
            }

            const rect = window.get_frame_rect();
            const deviates = Math.abs(rect.x - x) > Math.max(0, tolerancePx)
                || Math.abs(rect.y - y) > Math.max(0, tolerancePx)
                || Math.abs(rect.width - width) > Math.max(0, tolerancePx)
                || Math.abs(rect.height - height) > Math.max(0, tolerancePx);
            const maximized = window.maximized_horizontally || window.maximized_vertically;
            if (tolerancePx >= 0 && !deviates && !maximized)
                return 0;

            if (maximized) {
                window.unmaximize(Meta.MaximizeFlags.HORIZONTAL | Meta.MaximizeFlags.VERTICAL);
            }
            window.move_resize_frame(false, x, y, width, height);
            return 0;
        } catch (error) {
            this._lastError = `${error.message}\n${error.stack || ''}`;
            logError(error, 'Illumina MoveWindow');
            return 2;
        }
    }

    SetMinimized(title, prefixMatch, minimized) {
        this._lastError = '';
        if (!this._validTitle(title)) {
            this._lastError = `Invalid title: ${title}`;
            return 2;
        }
        try {
            const window = this._findWindow(title, prefixMatch);
            if (!window)
                return 1;
            if (minimized) {
                window.minimize();
            } else {
                window.unminimize();
                window.raise();
            }
            return 0;
        } catch (error) {
            this._lastError = `${error.message}\n${error.stack || ''}`;
            logError(error, 'Illumina SetMinimized');
            return 2;
        }
    }

    WindowExists(title, prefixMatch) {
        this._lastError = '';
        if (!this._validTitle(title)) {
            this._lastError = `Invalid title: ${title}`;
            return 2;
        }
        try {
            return this._findWindow(title, prefixMatch) ? 0 : 1;
        } catch (error) {
            this._lastError = `${error.message}\n${error.stack || ''}`;
            return 2;
        }
    }

    SetFullscreen(title, prefixMatch, x, y, width, height) {
        this._lastError = '';
        if (!this._validRequest(title, x, y, width, height, 0)) {
            this._lastError = `Invalid fullscreen request: ${title}`;
            return 2;
        }
        try {
            const window = this._findWindow(title, prefixMatch);
            if (!window)
                return 1;
            const monitor = this._monitorForRect(x, y, width, height);
            if (monitor < 0) {
                this._lastError = `No monitor contains target ${x},${y} ${width}x${height}`;
                return 2;
            }
            if (window.minimized)
                window.unminimize();
            window.move_to_monitor(monitor);
            if (!window.is_fullscreen())
                window.make_fullscreen();
            return 0;
        } catch (error) {
            this._lastError = `${error.message}\n${error.stack || ''}`;
            logError(error, 'Illumina SetFullscreen');
            return 2;
        }
    }

    SetTaskbarHidden(title, prefixMatch, hidden) {
        this._lastError = '';
        if (!this._validTitle(title)) {
            this._lastError = `Invalid title: ${title}`;
            return 2;
        }

        try {
            const window = this._findWindow(title, prefixMatch);
            if (!window)
                return 1;
            if (typeof window.set_skip_taskbar === 'function')
                window.set_skip_taskbar(hidden);
            else
                window.skip_taskbar = hidden;
            return 0;
        } catch (error) {
            this._lastError = `${error.message}\n${error.stack || ''}`;
            logError(error, 'Illumina SetTaskbarHidden');
            return 2;
        }
    }

    _validRequest(title, x, y, width, height, tolerancePx) {
        return this._validTitle(title)
            && Math.abs(x) <= 32768
            && Math.abs(y) <= 32768
            && width > 0 && width <= 16384
            && height > 0 && height <= 16384
            && tolerancePx >= -1 && tolerancePx <= 1024;
    }

    _validTitle(title) {
        return (title === 'Illumina'
            || title === 'Illumina - '
            || title.startsWith('Illumina — '))
            && title.length <= 256;
    }

    _findWindow(title, prefixMatch) {
        for (const actor of global.get_window_actors()) {
            const window = actor.meta_window;
            if (!window)
                continue;

            const classParts = [];
            for (const method of ['get_wm_class', 'get_wm_class_instance']) {
                if (typeof window[method] === 'function') {
                    const value = window[method]();
                    if (value)
                        classParts.push(value);
                }
            }
            const windowClass = classParts.join('.');
            if (!/chrome|chromium/i.test(windowClass))
                continue;

            const windowTitle = window.get_title() || '';
            if (prefixMatch ? windowTitle.startsWith(title) : windowTitle === title)
                return window;
        }
        return null;
    }

    _monitorForRect(x, y, width, height) {
        const centerX = x + Math.floor(width / 2);
        const centerY = y + Math.floor(height / 2);
        for (let index = 0; index < global.display.get_n_monitors(); index++) {
            const rect = global.display.get_monitor_geometry(index);
            if (centerX >= rect.x && centerX < rect.x + rect.width
                && centerY >= rect.y && centerY < rect.y + rect.height)
                return index;
        }
        return -1;
    }
}
