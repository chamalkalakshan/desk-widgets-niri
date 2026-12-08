// Desktop clock for the niri session (moved here from its own Quickshell config
// "bar-clock" on 2026-12-09, so it no longer needs a separate program: saves ~120 MB RAM).
// Used by shell.qml as  BarClock { enabled: root.niri } ; with enabled false nothing runs.
// Desktop clock for the niri session: a large clock in the bottom-right corner
// of every screen, on the desktop layer (behind windows). Always on; the time
// in Noctalia's bar stays visible too. Fades out while a window covers it.
// Slides up into place when it starts.
// Colours follow the wallpaper (Noctalia palette written by
// ~/.local/bin/noctalia-qt-colors). Redraws once a minute.
// Earlier top drop-down version (hid the bar's time, followed the window count):
// ~/.local/share/desk-widgets-unused/bar-clock.qml.top-dropdown

import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

Scope {
    id: root

    // false = no clock, no processes (e.g. Hyprland, which has Caelestia's clock)
    property bool enabled: true

    // ----- look -----
    readonly property int marginRight: 30       // from the right screen edge (same as the cards above)
    readonly property int marginBottom: 30      // from the bottom screen edge
    readonly property int timeSize: 84          // size of the numerals
    readonly property real calm: 0.72           // overall opacity: low so it does not draw the eye (0.55 was hard to read on busy wallpapers)
    readonly property string font: "Rubik"

    property var c: ({})
    function col(name, fallback) { return c[name] ? "#" + c[name] : fallback }
    // one soft colour for all of the text: a pale tint of the wallpaper's
    // accent (not plain white, not a strong colour)
    readonly property color ink: col("secondaryFixed", "#dce7c8")

    FileView {
        path: Quickshell.env("HOME") + "/.local/state/desk-widgets/noctalia-scheme.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try { root.c = JSON.parse(text()).colours ?? {} } catch (e) {}
        }
    }

    SystemClock { id: clock; precision: SystemClock.Minutes }
    readonly property date now: clock.date
    readonly property string hours: String(now.getHours() % 12 || 12)
    readonly property string minutes: String(now.getMinutes()).padStart(2, "0")
    readonly property string ampm: now.getHours() < 12 ? "AM" : "PM"

    // The bar's time widget (plugin chamalka/gpu-watts:bartime) hides on
    // "pop true"; tell it once to stay shown, in case the old clock left it hidden.
    Component.onCompleted: {
        if (!enabled) return;
        Quickshell.execDetached(["noctalia", "msg", "plugin",
            "chamalka/gpu-watts:bartime", "all", "pop", "false"]);
        rects.running = true;
    }

    // ----- hide while a window covers the clock -----
    // Rectangles ("output x y w h", screen pixels) of the windows on each
    // screen's visible workspace; tiled windows scrolled out of view have no
    // position and are left out.
    property var windowRects: []
    Process {
        id: rects
        command: ["sh", "-c",
            "niri msg -j workspaces | jq -c '[.[] | select(.is_active) | {key: (.id|tostring), value: .output}] | from_entries' > \"${XDG_RUNTIME_DIR:-/tmp}/bar-clock-ws.json\"; "
            + "niri msg -j windows | jq -r --slurpfile ws \"${XDG_RUNTIME_DIR:-/tmp}/bar-clock-ws.json\" "
            + "'.[] | select(.layout.tile_pos_in_workspace_view != null) | ($ws[0][(.workspace_id|tostring)]) as $o | select($o != null) "
            + "| \"\\($o) \\(.layout.tile_pos_in_workspace_view[0]) \\(.layout.tile_pos_in_workspace_view[1]) \\(.layout.tile_size[0]) \\(.layout.tile_size[1])\"'"]
        stdout: StdioCollector {
            onStreamFinished: {
                const list = [];
                for (const line of text.trim().split("\n")) {
                    const p = line.trim().split(" ");
                    if (p.length !== 5) continue;
                    list.push({ output: p[0], x: +p[1], y: +p[2], w: +p[3], h: +p[4] });
                }
                root.windowRects = list;
            }
        }
    }
    Timer { id: soon; interval: 80; onTriggered: rects.running = true }
    Process {   // niri's change events (window opened / closed / moved / resized, workspace switched)
        running: root.enabled
        command: ["niri", "msg", "-j", "event-stream"]
        stdout: SplitParser {
            onRead: line => {
                if (/^\{"(Window(sChanged|OpenedOrChanged|Closed|LayoutsChanged)|Workspace(sChanged|Activated))/.test(line))
                    soon.restart();
            }
        }
    }
    // true when a window on the given screen overlaps the clock's area
    function covered(screen, clockW, clockH) {
        if (!screen) return false;
        const right = screen.width - marginRight, left = right - clockW;
        const bottom = screen.height - marginBottom, top = bottom - clockH;
        for (const r of windowRects) {
            if (r.output !== screen.name) continue;
            if (r.x < right && r.x + r.w > left && r.y < bottom && r.y + r.h > top)
                return true;
        }
        return false;
    }

    Variants {
        model: root.enabled ? Quickshell.screens : []

        PanelWindow {
            id: win
            required property var modelData
            screen: modelData

            WlrLayershell.layer: WlrLayer.Bottom      // behind windows and Noctalia's panels
            WlrLayershell.namespace: "bar-clock"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"
            mask: Region {}          // clicks pass through to the desktop

            anchors { bottom: true; right: true }
            margins { bottom: root.marginBottom; right: root.marginRight }
            implicitWidth: 640
            implicitHeight: 200

            Item {
                id: pill
                anchors.right: parent.right
                width: parent.width
                height: col.implicitHeight

                // dark halo round the letters (centred, wide) so the text stays readable
                // on busy or bright wallpapers (2026-12-04; was 0.5 opacity, 3 px down)
                layer.enabled: true
                layer.effect: MultiEffect {
                    shadowEnabled: true
                    shadowColor: "#000000"
                    shadowOpacity: 0.9
                    shadowBlur: 1.0
                    blurMax: 24
                    shadowScale: 1.02
                    shadowVerticalOffset: 1
                    autoPaddingEnabled: true
                }

                // slides up from the bottom edge when it starts; fades out and
                // sinks a little while a window covers it, comes back when free
                property bool started: false
                Component.onCompleted: started = true
                readonly property bool hidden: root.covered(win.modelData, col.implicitWidth, height)
                readonly property bool shown: started && !hidden
                y: shown ? parent.height - height : parent.height - height + 40
                opacity: shown ? root.calm : 0
                Behavior on y { NumberAnimation { duration: pill.shown ? 520 : 380; easing.type: pill.shown ? Easing.OutBack : Easing.InOutCubic; easing.overshoot: 1.2 } }
                Behavior on opacity { NumberAnimation { duration: pill.shown ? 420 : 300; easing.type: Easing.InOutQuad } }

                Column {
                    id: col
                    // flush with the bottom-right corner of the window; the
                    // window's margins line its right edge up with the cards above
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    spacing: 2

                    // one colour throughout; the contrast is in the weights:
                    // medium hour, light minutes
                    // Both lines start on the same left edge: the date begins
                    // exactly under the hour's first stroke (the numeral's
                    // built-in side space is measured and matched).
                    Row {
                        spacing: 0
                        Text {
                            id: hourText
                            text: root.hours
                            color: root.ink
                            font { family: root.font; pixelSize: root.timeSize; weight: Font.Medium }
                        }
                        Text {
                            anchors.baseline: hourText.baseline
                            text: ":"
                            color: root.ink
                            opacity: 0.55
                            font { family: root.font; pixelSize: root.timeSize; weight: Font.Light }
                        }
                        Text {
                            anchors.baseline: hourText.baseline
                            text: root.minutes
                            color: root.ink
                            font { family: root.font; pixelSize: root.timeSize; weight: Font.Light }
                        }
                        Text {
                            // sits on the same baseline as the numerals
                            anchors.baseline: hourText.baseline
                            leftPadding: 8
                            text: root.ampm
                            color: root.ink
                            opacity: 0.7
                            font { family: root.font; pixelSize: 20; weight: Font.Medium }
                        }
                    }

                    TextMetrics { id: hourInk; font: hourText.font; text: root.hours }
                    TextMetrics { id: dateInk; font: dateText.font; text: dateText.text }
                    Text {
                        id: dateText
                        leftPadding: Math.max(0, hourInk.tightBoundingRect.x - dateInk.tightBoundingRect.x)
                        text: Qt.formatDateTime(root.now, "dddd, d MMMM")
                        color: root.ink
                        opacity: 0.92
                        font { family: root.font; pixelSize: 20; weight: Font.Normal }
                    }
                }
            }
        }
    }
}
