import Gio from 'gi://Gio';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

const XML = `<node>
  <interface name="org.rustdesk.TeamCursor">
    <method name="GetPosition">
      <arg name="x" type="i" direction="out"/>
      <arg name="y" type="i" direction="out"/>
    </method>
    <method name="GetState">
      <arg name="x" type="i" direction="out"/>
      <arg name="y" type="i" direction="out"/>
      <arg name="buttons" type="u" direction="out"/>
    </method>
  </interface>
</node>`;

export default class CursorPositionExtension extends Extension {
    enable() {
        this._object = Gio.DBusExportedObject.wrapJSObject(XML, {
            GetPosition() {
                const [x, y] = global.get_pointer();
                return [Math.round(x), Math.round(y)];
            },
            GetState() {
                const [x, y, modifiers] = global.get_pointer();
                // Clutter BUTTON1_MASK and BUTTON3_MASK, normalized for the wire.
                const buttons = ((modifiers & 256) ? 1 : 0) |
                    ((modifiers & 1024) ? 2 : 0);
                return [Math.round(x), Math.round(y), buttons];
            },
        });
        this._object.export(Gio.DBus.session, '/org/rustdesk/TeamCursor');
    }

    disable() {
        this._object?.unexport();
        this._object = null;
    }
}
