// Desktop buddy: a small creature that lives on the desktop.
// - eyes follow the mouse cursor while it moves (then look straight ahead again), it blinks and breathes
// - hover: it perks up; click: it hops and says something (no drag and drop: removed 2026-12-09)
// - mood follows the system: sweats when the CPU is hot, sad on low battery, sleeps late at night
//   (from 22:00 it also says bedtime lines)
//   or when the mouse has been still for a long while
// - it only shows on an empty workspace (no windows): about 2.5 s after you get there it pops up
//   out of the ground with a wobble, a hop, sparkles and a "Hi!",
//   then it is lively: tricks every few seconds, longer strolls, and it chats by itself.
//   When a window is open on the workspace it fades out and everything stops (no timers, no drawing)
// - while the screen is locked it is gone (the desktop shows through the lock screen);
//   helpers/lock-notify tells it the moment the lock starts and ends
// - on a laptop its energy follows the power profile (a PC without a battery is always lively):
//   "power saver" = asleep (nothing runs until you hover or click it);
//   "balanced" = calm: a trick every 30-45 s, no breathing animation, slower cursor tracking,
//   dozes off after 15 idle minutes;
//   "performance" = lively: a trick every 2-4 s, strolls and chatter, breathing, never dozes off
// - every few seconds it does a trick by itself: spin, dance, big jump, stroll, wink, look around
// - colours are taken from the wallpaper scheme (through `shell`) and made more vivid; when the
//   wallpaper changes it notices and celebrates
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.UPower
import Quickshell.Wayland

Scope {
    id: pet

    required property var shell          // the ShellRoot: colours, cpuTemp, cpu, batPct, batStatus, preview
    // Which desktop: the host sets `niri` or `kde` to true; anything else is taken as Hyprland.
    readonly property bool onNiri: shell.niri === true
    readonly property bool onKde: shell.kde === true
    readonly property bool onHypr: !onNiri && !onKde
    // Where it keeps its memory (position, lines said, lock state); the host may set `stateDir`.
    readonly property string stateDir: shell.stateDir ? shell.stateDir : Quickshell.env("HOME") + "/.local/state/desk-widgets"

    // ---------- Settings ----------
    readonly property bool enabled: true
    readonly property real size: 1.45               // 1 = original size
    readonly property int trickEverySec: 5          // a trick by itself about this often (plus up to 4 s)
    readonly property int trickEverySecEmpty: 2     // the same on an empty workspace (plus up to 2 s)
    readonly property int trickEverySecBeside: 12   // next to a lone window you are working in (plus up to 4 s)
    readonly property int sleepAfterIdleMin: 10     // falls asleep after this many minutes without mouse movement
    readonly property bool onlyOnEmptyWorkspace: true   // false = always on the desktop
    readonly property real appearDelaySec: 2.5      // wait this long on an empty workspace before popping up
    readonly property bool stayOnLeftHalf: true     // never cross the middle of the screen
    // where it stands: its feet right on the bottom edge of the screen.
    // niri: the screen edge itself; Hyprland: on Caelestia's bottom screen border; KDE: on the panel
    readonly property real groundBottom: onNiri ? -15 : -4
    readonly property bool batteryAware: true       // calm down while running on battery
    readonly property int trickEverySecBattery: 30  // tricks in calm mode: balanced profile, or on battery (plus up to 15 s)
    readonly property int sleepAfterIdleMinBattery: 15
    readonly property bool paceByPowerProfile: true // laptops only (needs a battery): energy follows the power profile: power saver = asleep, balanced = a little
                                                    // active, performance = very active. false = by battery / mains as before
    readonly property bool sleepInCorner: true      // before it sleeps it walks to the bottom-left corner
    readonly property bool sleepInPowerSaver: true  // power profile "power saver": it sleeps (hover or click wakes it for a moment)
    readonly property int nightFrom: 1              // also sleeps between these hours
    readonly property int nightTo: 6

    // ---------- Colours from the wallpaper ----------
    // The scheme's colours are quite muted, so keep the hue and raise the saturation.
    function vivid(c, sat, lightMin, lightMax) {
        if (c.hslSaturation < 0.06) return c;        // grey wallpaper: stay grey
        return Qt.hsla(c.hslHue, Math.max(c.hslSaturation, sat), Math.max(lightMin, Math.min(lightMax, c.hslLightness)), 1);
    }
    property color bodyColor: vivid(shell.primary, 0.62, 0.60, 0.74)
    property color accentColor: vivid(shell.tertiary, 0.70, 0.62, 0.78)
    readonly property color footColor: Qt.darker(bodyColor, 1.4)
    Behavior on bodyColor { ColorAnimation { duration: 900 } }
    Behavior on accentColor { ColorAnimation { duration: 900 } }

    // ---------- Poses ----------
    // idle, sleep (lies flat), walk (feet step, looks where it goes), happy (arched eyes, hearts),
    // curious (tilts its head, "?"), working (little laptop while the CPU is busy), peek (looks over
    // the edge before it climbs out), wave (when it says hello, and as a trick)
    readonly property real workingFromCpu: 0.30     // CPU busier than this: it gets its laptop out (puts it away under 0.20)
    property bool working: false
    property bool curious: false
    property bool waving: false
    property real sink: 0              // how far it is still down behind the edge (peek)
    property real stepPhase: 0         // walking: drives the feet
    readonly property bool atWork: working && !asleep && speech === "" && !hovered && sink === 0 && !waving && !curious
                                   && !walk.running && !spin.running && !dance.running && !bigJump.running
    function wave() { waving = true; waveOff.restart() }
    Timer { id: waveOff; interval: 1700; onTriggered: pet.waving = false }

    // ---------- State ----------
    property real posLeft: 130
    property real posBottom: groundBottom
    property real cursorX: -1
    property real cursorY: -1
    property real lastMove: Date.now()
    property real awakeUntil: 0
    property real now: Date.now()
    property bool hovered: false
    property bool blink: false
    property string lastKind: ""
    property string speech: ""
    // tricks
    property real burst: 0             // 0..1, drives the little symbols that fly out
    property string burstGlyph: "✦"
    property bool lookForce: false     // eyes follow lookO instead of the cursor
    property real lookO: 0
    property int winkEye: -1
    property int lastTrick: -1
    property bool settled: false       // false for the first seconds, so start-up isn't taken for a wallpaper change

    readonly property bool idle: now - lastMove > 8000
    // something is going on: worth the per-frame redraw of breathing
    readonly property bool busyLook: !idle || speech !== "" || hovered || walk.running
    // the z's float only at the start of a nap
    property bool zzzFresh: false
    onAsleepChanged: { zzzFresh = asleep; if (asleep) zzzStop.restart() }
    Timer { id: zzzStop; interval: 20000; onTriggered: pet.zzzFresh = false }
    readonly property bool night: { const h = new Date(now).getHours(); return nightFrom <= nightTo ? (h >= nightFrom && h < nightTo) : (h >= nightFrom || h < nightTo) }
    property bool emptyWs: false       // the current workspace has no windows
    // niri: left edge (px) of the lone floating window in the middle, -1 = no such window.
    // While there is one the buddy keeps to the left of it (on a small screen: the left corner).
    property real loneLeft: -1
    onLoneLeftChanged: {
        const m = maxLeft();
        if (posLeft <= m) return;
        if (shown && fadeIn && !enter.running) {      // on screen: walk over
            walkDir = -1; walkTo = m;
            walkMs = Math.max(800, Math.round(Math.abs(walkTo - posLeft) * 9 / 400) * 400);
            walk.restart();
        } else {
            walk.stop(); posLeft = m;
        }
    }
    // shown = the window exists and things run; fade = what the opacity animates towards
    property bool shown: !onlyOnEmptyWorkspace
    property bool fadeIn: !onlyOnEmptyWorkspace
    property bool locked: false        // the screen is locked (the desktop shows through the lock screen)
    readonly property bool live: enabled && shown && !locked
    // niri: stay where it is through a lock (it is hidden by the lock screen
    // anyway) and only pause: nothing runs or redraws until the unlock. In
    // Hyprland it still leaves, because the desktop can show through that lock screen.
    readonly property bool stayWhenLocked: onNiri || onKde
    property real unlockedAt: 0        // when the screen was last unlocked: the next entrance says welcome back
    function welcomeLine() {
        const h = new Date().getHours();
        const lines = ["Welcome back! I kept your seat warm.", "You're back! I didn't cry. Much.", "I guarded everything. Nobody came.",
                       "Missed you! It was so quiet.", "Yay, my human is back!",
                       h < 12 ? "Good morning, sunshine!" : h < 18 ? "Good afternoon! Snack time?" : "Good evening! Cosy time."];
        return pick(lines);
    }
    onLockedChanged: {
        if (locked) {
            if (stayWhenLocked) {
                // frozen in place: `live` is false, so every timer and animation stops
                speech = "";
                return;
            }
            // gone at once, no exit animation
            appearTimer.stop(); vanishTimer.stop(); enter.stop(); leave.stop();
            speech = "";
            if (onlyOnEmptyWorkspace) { fadeIn = false; shown = false }
        } else {
            lastMove = Date.now(); now = Date.now();
            unlockedAt = Date.now();
            if (stayWhenLocked && shown) {
                // already standing there: just wake up and say hello
                unlockedAt = 0;
                awakeUntil = Date.now() + 15000; speech = welcomeLine(); hush.restart(); wave();
            } else if (!onlyOnEmptyWorkspace) { awakeUntil = Date.now() + 15000; speech = welcomeLine(); hush.restart() }
            else if (roomy) appearTimer.restart();
        }
    }
    // ---------- Out of the way while the computer is working hard ----------
    // Strained for ~8 s (CPU, memory, GPU power or CPU temperature high) -> says so
    // and leaves; nothing of it runs or draws while away. Calm for ~30 s -> back.
    readonly property bool stepAsideWhenBusy: true
    property bool away: false
    property bool backFromBusy: false
    property int strainTicks: 0
    property int calmTicks: 0
    readonly property real gpuLoad: shell.gpuWatts >= 0 && shell.gpuWattsMax > 0 ? shell.gpuWatts / shell.gpuWattsMax : 0
    readonly property bool strained: shell.cpu >= 0.75 || shell.ram >= 0.90 || gpuLoad >= 0.60 || shell.cpuTemp >= 85
    readonly property bool calm: shell.cpu < 0.50 && shell.ram < 0.85 && gpuLoad < 0.40 && shell.cpuTemp < 80
    readonly property bool roomy: emptyWs && !away     // there is room and spare power for it
    Timer {
        interval: 2000; repeat: true
        running: pet.enabled && pet.stepAsideWhenBusy && !pet.locked && pet.emptyWs
        onTriggered: {
            if (!pet.away) {
                pet.strainTicks = pet.strained ? pet.strainTicks + 1 : 0;
                if (pet.strainTicks >= 4 && !stepAside.running) {
                    const why = pet.shell.ram >= 0.90 ? "Memory's tight." : pet.shell.cpuTemp >= 85 ? "Getting hot in here."
                              : pet.gpuLoad >= 0.60 ? "GPU's working hard." : "CPU's busy.";
                    if (pet.shown) { pet.speech = why + " I'll step aside!"; hush.restart() }
                    stepAside.restart();
                }
            } else {
                pet.calmTicks = pet.calm ? pet.calmTicks + 1 : 0;
                if (pet.calmTicks >= 15) { pet.calmTicks = 0; pet.strainTicks = 0; pet.backFromBusy = true; pet.away = false }
            }
        }
    }
    Timer { id: stepAside; interval: 1800; onTriggered: { pet.calmTicks = 0; pet.away = true } }
    onRoomyChanged: {
        if (!onlyOnEmptyWorkspace) return;
        if (roomy) {
            if (!locked) appearTimer.restart();
        } else {
            appearTimer.stop();
            enter.stop();
            // stop talking as it leaves: a line still up would flash again when it comes back
            hush.stop();
            speech = "";
            leave.restart();
            fadeIn = false;
            vanishTimer.restart();
        }
    }
    Timer {
        id: appearTimer
        interval: pet.appearDelaySec * 1000
        onTriggered: {
            vanishTimer.stop();
            pet.speech = "";
            pet.lastMove = Date.now();
            pet.now = Date.now();
            pet.awakeUntil = Math.max(pet.awakeUntil, pet.now + 7000);   // awake long enough to climb out and say hello
            pet.shown = true;
            pet.fadeIn = true;
            leave.stop();
            enter.restart();
        }
    }
    Timer { id: vanishTimer; interval: 450; onTriggered: if (!pet.fadeIn) pet.shown = false }
    // calm mode (no breathing animation, slow cursor tracking, few tricks, no lively mode):
    // by power profile it is on in "balanced" and off in "performance"; otherwise on while on battery
    // only on a machine with a battery (a laptop); a desktop PC is simply always lively
    readonly property bool byProfile: paceByPowerProfile && shell.batPct > 0
    readonly property bool perf: PowerProfiles.profile === PowerProfile.Performance
    readonly property bool saver: byProfile ? !perf : batteryAware && shell.batStatus === "Discharging"
    // lively only on a really empty workspace; next to a lone window (you are working
    // in it) it stays calm: fewer tricks, and it may doze off
    readonly property bool lively: roomy && !saver && loneLeft < 0
    onLivelyChanged: if (lively) { now = Date.now(); trickTimer.interval = 1200; trickTimer.restart() }
    onSaverChanged: {
        trickTimer.interval = (saver ? trickEverySecBattery : trickEverySec) * 1000;
        trickTimer.restart();
        modeSay.restart();
    }
    // the mode changed (power profile, or battery / mains): say so once things have settled
    Timer {
        id: modeSay
        interval: 60
        onTriggered: {
            if (!pet.settled) return;
            pet.now = Date.now();
            if (pet.powerSave) {
                pet.awakeUntil = pet.now + 4000;
                pet.speech = "Power saver... nap time.";
            } else {
                pet.awakeUntil = pet.now + 15000;
                pet.speech = pet.byProfile ? (pet.saver ? "Balanced mode. Taking it easy." : "Performance mode! Full energy!")
                                                    : (pet.saver ? "On battery. Saving a little." : "Plugged in! Full energy!");
                if (!pet.saver) { pet.burstGlyph = "✦"; burstAnim.restart(); spin.restart() }
            }
            hush.restart();
        }
    }
    readonly property bool powerSave: sleepInPowerSaver && shell.batPct > 0 && PowerProfiles.profile === PowerProfile.PowerSaver
    onPowerSaveChanged: modeSay.restart()
    // sleepy: first it walks to its corner (bottom left), there it lies down
    readonly property real bedLeft: -62      // window position that puts the lying buddy about 10 px from the left screen edge
    property bool bedWalk: false
    readonly property bool asleep: wantSleep && !bedWalk
    onWantSleepChanged: {
        if (!wantSleep) { bedWalk = false; return }
        if (!sleepInCorner || !shown || !fadeIn || locked) return;
        const far = posLeft - bedLeft;
        if (Math.abs(far) < 12 && Math.abs(posBottom - groundBottom) < 4) return;
        walkDir = far > 0 ? -1 : 1; walkTo = bedLeft;
        walkMs = Math.max(800, Math.round(Math.abs(far) * 9 / 400) * 400);
        bedDrop.restart();
        walk.restart();
        if (speech === "") { speech = "*yawn* Bedtime..."; hush.restart() }   // after the walk starts: box sized for the bed
        bedWalk = true;     // after the restart: a walk that was already running stops first, and that clears it
    }
    NumberAnimation { id: bedDrop; target: pet; property: "posBottom"; to: pet.groundBottom; duration: 600; easing.type: Easing.InOutQuad }
    readonly property bool wantSleep: now > awakeUntil && !hovered
                                   && (powerSave || (!lively && (night || now - lastMove > (saver ? sleepAfterIdleMinBattery : sleepAfterIdleMin) * 60000)))
    readonly property bool hot: shell.cpuTemp >= 85
    readonly property bool lowBattery: shell.batPct > 0 && shell.batPct <= 20 && shell.batStatus !== "Charging"
    readonly property string mood: asleep ? "sleep" : face !== "" ? face : speech !== "" ? "talk" : hot ? "hot" : lowBattery ? "sad" : hovered ? "happy" : "normal"

    Timer { interval: 1000; running: pet.live; repeat: true; onTriggered: pet.now = Date.now() }
    Timer { interval: 6000; running: true; onTriggered: pet.settled = true }

    // ---------- Wallpaper changed: celebrate ----------
    Timer {
        id: wallpaperCheer
        interval: 1200
        onTriggered: {
            pet.awakeUntil = Date.now() + 60000;
            pet.now = Date.now();
            pet.speech = "Ooh, new wallpaper!";
            hush.restart();
            pet.burstGlyph = "✦";
            burstAnim.restart();
            spin.restart();
        }
    }
    Connections {
        target: pet.shell
        function onPrimaryChanged() { if (pet.settled) wallpaperCheer.restart() }
        function onCpuChanged() {
            if (!pet.working && pet.shell.cpu >= pet.workingFromCpu) pet.working = true;
            else if (pet.working && pet.shell.cpu < 0.20) pet.working = false;
        }
    }

    // ---------- Tricks it does by itself ----------
    Timer {
        id: trickTimer
        interval: pet.trickEverySec * 1000
        running: pet.live && !pet.asleep
        repeat: true
        onTriggered: {
            interval = pet.saver ? (pet.trickEverySecBattery + Math.random() * 15) * 1000
                     : pet.lively ? (pet.trickEverySecEmpty + Math.random() * 2) * 1000
                     : pet.loneLeft >= 0 ? (pet.trickEverySecBeside + Math.random() * 4) * 1000
                                  : (pet.trickEverySec + Math.random() * 4) * 1000;
            if (pet.speech !== "" || enter.running || spin.running || dance.running || bigJump.running || walk.running || hop.running) return;
            let n;
            // on an empty workspace: strolls and chatter come up more often
            const choices = pet.lively ? [0, 1, 2, 3, 3, 4, 5, 6, 6, 6, 6, 6, 7] : [0, 1, 2, 3, 4, 5, 6, 6, 6, 6, 6, 7];
            do { n = choices[Math.floor(Math.random() * choices.length)] } while (n === pet.lastTrick && n !== 6);
            pet.lastTrick = n;
            if (n === 0) spin.restart();
            else if (n === 1) { pet.burstGlyph = "♪"; burstAnim.restart(); dance.restart() }
            else if (n === 2) bigJump.restart();
            else if (n === 3) pet.stroll();
            else if (n === 4) { pet.winkEye = Math.random() < 0.5 ? 0 : 1; pet.burstGlyph = "♥"; burstAnim.restart(); unwink.restart(); hop.restart() }
            else if (n === 5) lookAround.restart();
            else if (n === 7) pet.wave();
            else pet.chatter();
        }
    }

    // says something by itself (empty workspace only)
    // cute and silly things it says
    readonly property var cuteLines: [
        "I'm not short. I'm fun-sized.", "Do I have knees? Nobody knows. Not even me.",
        "You're my favourite human. Don't tell the others.", "I'm 90% squish and 10% opinions.",
        "Boop me. I dare you.", "I saved you a seat. It's the whole desktop.", "Made of pixels and pure love.",
        "Tiny paws, huge dreams.", "My ears pick up good vibes only.", "I practised my wave all night. *wave*",
        "Hold on, doing my cute face... done!", "I don't bite. I nibble. Gently.", "I'm a bean with ambition.",
        "Gold stars for everyone today. Even me.", "Today's to-do: be round. Nailed it.",
        "I'd hug you, but my arms are 3 pixels long.", "I'm not lost. I'm exploring the corner.",
        "Can I keep you? You seem nice.", "*wiggles for no reason*", "Your wallpaper smells like trees. I checked.",
        "I'm small enough to fit in your heart. Scoot over.", "Proud of you! For what? Everything.",
        "I named the cursor Gerald. He's very fast.", "Sometimes I bounce just to feel alive.",
        "My dream: a tiny hat.", "It's always snack o'clock somewhere.", "I'm round because corners are scary.",
        "Pat pat. That's you, being patted.", "I have one brain cell and it's dancing.",
        "Sending you a pixel hug. Small, but warm.", "I believe in you. And in naps.", "I'm baby.",
        "Smol but mighty!", "Bloop!", "Mlem.", "Eep!", "Hehe.", "*happy squeak*", "Nyoom!"
    ]
    // near bedtime (bedtimeFrom until nightTo, i.e. 22:00-06:00) it also says these, added 2026-12-09
    readonly property int bedtimeFrom: 22
    readonly property bool bedtime: { const h = new Date(now).getHours(); return h >= bedtimeFrom || h < nightTo }
    readonly property var bedtimeLines: [
        "It's getting late. Pyjamas time?", "*yawn* Sorry. That one escaped.",
        "One more episode? I won't tell anyone. But your eyes will.",
        "Bedtime is just a save point for humans.", "The moon is up. That's our cue.",
        "My eyelids weigh about a gigabyte each right now.", "Sleep is the best update. No reboot needed.",
        "Tomorrow-you will thank tonight-you for sleeping.", "Even the CPU fans want a nap.",
        "Counting sheep... 1... 2... 404 sheep not found.", "Teeth brushed? I brushed my pixels.",
        "Dream big. Then dream some more.", "Last one to bed is a sleepy potato. I'm the potato.",
        "Lights low, blanket on, worries off.", "Good night, keyboard. Good night, mouse. Good night, you.",
        "The bugs will still be there tomorrow. Promise.", "Hot cocoa and bed? Best combo ever.",
        "Shhh... the wallpaper is already asleep.", "Screens off soon? Your eyes say please.",
        "Snuggle mode: loading... loading...", "Tomorrow is a fresh new tab."]
    readonly property var funnyLines: [
        "I'd close a window, but they're bigger than me.",
        "I read your terminal and nodded like I understood.", "I'm not lazy. I'm in power-saving mode.",
        "My hobbies: sitting. Advanced sitting. Expert sitting.",
        "I tried to catch the cursor. The cursor won. Again.", "I ate a cookie. It was from your browser. Sorry.",
        "Wi-Fi is just spicy air.", "There are 10 kinds of buddies. I'm both.",
        "Tried turning me off and on? Please don't.", "404: worries not found.",
        "I asked the CPU for a joke. It gave me heat.", "Why is it a desktop if I can't have a desk?",
        "I don't have bugs. I have surprise features.", "Rubber duck debugging? I'm cheaper and rounder.",
        "Ctrl+Z for real life when?", "My therapist says I'm too attached to this corner.",
        "Who needs legs when you have bounce?", "I put the 'cute' in 'execute'.",
        "Loading cuteness... 99%... 99%... 99%...", "Error: too adorable. Please restart your heart.",
        "Asleep isn't crashed. I'm resting my RAM.", "No windows? Spotlight on me! *bows*",
        "Counted your wallpaper trees: 4,000 + 1 squirrel.",
        "git commit -m \"buddy did nothing wrong\"", "sudo make me a sandwich.", "It works on my desktop. Ship it.",
        "Seafood diet: I see food. I'm pixels. Sad.", "pacman -Syu is my daily cardio.",
        "I read the Arch Wiki for fun. Don't judge.", "Partial upgrades? Not on my watch.",
        "I updated. Everything still works. Suspicious.", "Arch didn't break. It's just... rolling.",
        "AUR? More like AURgh, compile time.", "yay -S snacks. 0 packages found. Devastating.",
        "Installed Arch once. Told everyone. Twice.", "Ah, a new kernel. Time to pray.",
        "Rolling release? I just roll. No release.", "Read the news before -Syu. Ask me how I know.",
        "Breaking news: Arch update went fine!", "I'd tell you a pacman joke, but it needs a rebuild.",
        "My uptime ends where your kernel update begins.", "RTFM? I am the M. Read me.",
        "Arch users don't nap. They wait for mirrors."
    ]
    // Lines said lately, oldest first; kept in a file so hiding, coming back or a
    // restart doesn't bring the same line again soon.
    readonly property int recentMax: 70
    property var recent: []
    FileView {
        id: saidStore
        path: pet.stateDir + "/pet-said.json"
        blockLoading: true
        printErrors: false
    }
    // a random line not said lately; if every one was, the one said longest ago
    function pick(lines, remember) {
        const fresh = lines.filter(l => recent.indexOf(l) < 0);
        let l;
        if (fresh.length > 0) {
            l = fresh[Math.floor(Math.random() * fresh.length)];
        } else {
            l = lines[0];
            for (const c of lines) if (recent.indexOf(c) < recent.indexOf(l)) l = c;
        }
        if (remember !== false) said(l);
        return l;
    }
    function said(l) {
        const r = recent.filter(x => x !== l);
        r.push(l);
        recent = r.slice(-recentMax);
        saidStore.setText(JSON.stringify(recent));
    }

    // says something by itself
    function chatter() {
        const t = Math.round(shell.cpuTemp);
        const h = new Date().getHours();
        const facts = [
            "So much room in here!", "Look at that wallpaper.", "La la la ♪", "Watch this!", "Wheee!",
            "Want to open something?", "I could do this all day.", "Psst. Hi.", "Nothing to do? Same.",
            "Dance break!", "It's quiet... too quiet.", greeting(),
            t > 0 ? "CPU at " + t + " °C. " + (t >= 80 ? "I'm melting!" : t >= 60 ? "Toasty." : "Cosy.") : "All good here.",
            shell.batPct > 0 ? (shell.batPct <= 25 ? "Battery " + shell.batPct + "%. Feed the laptop!" : "Battery " + shell.batPct + "%. Plenty of juice.") : "Hello!",
            h >= 23 || h < 5 ? "It's late. Bed? No? Okay, me neither." : h >= 12 && h < 14 ? "Lunch time? I'll have what you're having." : "Stretch! Arms up! ...I'll watch.",
            "Drink some water. I can't, I'm pixels."
        ];
        const r = Math.random();
        const lines = bedtime && Math.random() < 0.5 ? bedtimeLines : r < 0.42 ? cuteLines : r < 0.84 ? funnyLines : facts.filter(l => recent.indexOf(l) < 0).length ? facts : funnyLines;
        pet.speech = pick(lines);
        hush.restart();
        if (Math.random() < 0.5) { pet.burstGlyph = "✦"; burstAnim.restart() }
        hop.restart();
    }
    Timer { id: unwink; interval: 650; onTriggered: pet.winkEye = -1 }
    NumberAnimation { id: burstAnim; target: pet; property: "burst"; from: 0.02; to: 1; duration: 1100; easing.type: Easing.OutCubic; onFinished: pet.burst = 0 }

    SequentialAnimation {
        id: lookAround
        ScriptAction { script: { pet.lookO = 0; pet.lookForce = true; pet.curious = true } }
        NumberAnimation { target: pet; property: "lookO"; to: -1; duration: 350; easing.type: Easing.InOutQuad }
        PauseAnimation { duration: 450 }
        NumberAnimation { target: pet; property: "lookO"; to: 1; duration: 500; easing.type: Easing.InOutQuad }
        PauseAnimation { duration: 450 }
        NumberAnimation { target: pet; property: "lookO"; to: 0; duration: 300; easing.type: Easing.InOutQuad }
        ScriptAction { script: { pet.lookForce = false; pet.curious = false } }
    }

    // a short walk along the desktop
    property real walkTo: 0
    property int walkDir: 1
    property int walkMs: 2400
    function stroll() {
        const maxLeft = pet.maxLeft();
        let dir = Math.random() < 0.5 ? -1 : 1;
        const dist = pet.lively ? 260 + Math.random() * 380 : 140 + Math.random() * 160;
        if (posLeft + dir * dist < 20 || posLeft + dir * dist > maxLeft - 20) dir = -dir;
        walkDir = dir;
        walkTo = Math.max(Math.min(0, maxLeft), Math.min(maxLeft, posLeft + dir * dist));
        if (Math.abs(walkTo - posLeft) < 30) return;      // no room to stroll (in the corner next to a lone window)
        walkMs = Math.max(1200, Math.round(Math.abs(walkTo - posLeft) * 9 / 400) * 400);
        walk.restart();
    }

    Component.onCompleted: {
        posLeft = Math.max(0, Math.min(maxLeft(), posLeft));
        try {
            const r = JSON.parse(saidStore.text());
            if (Array.isArray(r)) recent = r.filter(x => typeof x === "string").slice(-recentMax);
        } catch (e) {}
    }
    // furthest right it may go (left edge of its window)
    function maxLeft() {
        const sw = Quickshell.screens[0] ? Quickshell.screens[0].width : 1920;
        const usual = (stayOnLeftHalf ? sw / 2 : sw) - 220 * size;
        // next to a lone window: stop where the widest quote box (centred on the buddy) still
        // ends 14 px short of that window, so the box never has to slide off-centre
        return loneLeft >= 0 ? Math.max(0, Math.min(usual, loneLeft - 220 * size - 4)) : usual;
    }
    // ---------- Mouse cursor position (from Hyprland) ----------
    Process {
        id: cursorProc
        command: ["hyprctl", "cursorpos"]
        stdout: StdioCollector {
            onStreamFinished: {
                const m = text.match(/(-?\d+)\s*,\s*(-?\d+)/);
                if (!m) return;
                const x = +m[1], y = +m[2];
                if (x !== pet.cursorX || y !== pet.cursorY) {
                    pet.cursorX = x; pet.cursorY = y;
                    pet.lastMove = Date.now();
                    pet.watching = true;
                    lookAway.restart();
                }
            }
        }
    }
    Timer {
        // look often while the mouse is moving, rarely when it is still
        // on battery: look less often, and not at all while asleep (hover or click wakes it)
        interval: pet.saver ? (pet.idle ? 3000 : 500) : (pet.idle ? 1000 : 120)
        running: pet.live && pet.onHypr && !(pet.saver && pet.asleep); repeat: true   // only Hyprland tells where the mouse is
        onTriggered: if (!cursorProc.running) cursorProc.running = true
    }

    // ---------- Is the current workspace empty? (from Hyprland) ----------
    Process {
        id: wsProc
        command: pet.onNiri
            ? ["sh", "-c", "niri msg -j workspaces; echo @@SPLIT@@; niri msg -j windows"]
            : ["hyprctl", "--batch", "-j", "activeworkspace ; locked"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (pet.onNiri) {
                    try {
                        const parts = text.split("@@SPLIT@@");
                        const ws = JSON.parse(parts[0]).find(w => w.is_focused);
                        // "empty" also when the only window is a floating one (the
                        // lone window in the middle): the buddy stays next to it
                        const mine = ws ? JSON.parse(parts[1]).filter(w => w.workspace_id === ws.id) : null;
                        if (mine) pet.emptyWs = mine.length === 0 || (mine.length === 1 && mine[0].is_floating);
                        if (mine && mine.length === 1 && mine[0].is_floating) {
                            const sw = Quickshell.screens[0] ? Quickshell.screens[0].width : 1920;
                            const lay = mine[0].layout || {};
                            const pos = lay.tile_pos_in_workspace_view;
                            pet.loneLeft = pos ? Math.max(0, pos[0]) : Math.max(0, (sw - (lay.window_size ? lay.window_size[0] : sw / 2)) / 2);
                        } else if (mine) {
                            pet.loneLeft = -1;
                        }
                    } catch (e) {}
                    return;
                }
                const w = text.match(/"windows":\s*(\d+)/);
                if (w) pet.emptyWs = +w[1] === 0;
                const l = text.match(/"locked":\s*(true|false)/);
                if (l) pet.locked = l[1] === "true";
            }
        }
    }
    // ---------- Is the screen locked? (told by Hyprland the moment it happens) ----------
    Process {
        command: [Quickshell.shellPath("helpers/lock-notify")]
        running: pet.enabled && pet.onHypr
        stdout: SplitParser {
            onRead: line => {
                if (line === "locked") pet.locked = true;
                else if (line === "unlocked") pet.locked = false;
                wsSoon.restart();   // and ask once more, in case a check was already under way
            }
        }
    }
    Timer {
        // Hyprland tells us when something changes (below); this is only a slow safety net
        interval: 20000; running: pet.enabled && !pet.onKde; repeat: true; triggeredOnStart: true   // KDE: told by KWin (below)
        onTriggered: if (!wsProc.running) wsProc.running = true
    }
    // niri: Noctalia's lock / unlock hooks write "locked" or "unlocked" into this file
    FileView {
        id: lockFile
        path: pet.onNiri ? pet.stateDir + "/lock-state" : ""
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: pet.locked = text().trim() === "locked"
    }
    // KDE Plasma: helpers/kwin-watch loads a small KWin script (helpers/kwin/desk-buddy.js)
    // and prints one JSON line per change: {"empty", "loneLeft"} for the current desktop and
    // {"locked"} from the screen saver. It also writes KDE's colours for the host shell.
    property bool kwOk: true
    Timer { id: kwBack; interval: 5000; onTriggered: pet.kwOk = true }
    Process {
        running: pet.enabled && pet.onKde && pet.kwOk
        command: ["python3", Quickshell.shellPath("helpers/kwin-watch")]
        onExited: { pet.kwOk = false; kwBack.restart() }
        stdout: SplitParser {
            onRead: line => {
                try {
                    const m = JSON.parse(line);
                    if (typeof m.empty === "boolean") pet.emptyWs = m.empty;
                    if (typeof m.loneLeft === "number") pet.loneLeft = m.loneLeft;
                    if (typeof m.locked === "boolean") pet.locked = m.locked;
                } catch (e) {}
            }
        }
    }
    function recheck() { wsSoon.restart() }
    Timer { id: wsSoon; interval: 150; onTriggered: if (!wsProc.running) wsProc.running = true; else wsSoon.restart() }
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            const n = event.name;
            if (n === "workspace" || n === "workspacev2" || n === "focusedmon" || n === "focusedmonv2"
                    || n === "openwindow" || n === "closewindow" || n === "movewindow" || n === "movewindowv2")
                wsSoon.restart();
        }
    }

    // eyes follow the cursor only while it moves, then go back to looking straight ahead
    property bool watching: false
    Timer { id: lookAway; interval: 1400; onTriggered: pet.watching = false }

    // ---------- Blinking ----------
    Timer {
        interval: 2200 + Math.random() * 3800
        running: pet.live && !pet.asleep; repeat: true
        onTriggered: { pet.blink = true; unblink.restart(); interval = 2200 + Math.random() * 3800 }
    }
    Timer { id: unblink; interval: 130; onTriggered: pet.blink = false }

    // ---------- Talking ----------
    Timer { id: hush; interval: Math.max(3800, pet.speech.length * 80) + pet.speech.length * 24;   // long lines stay up longer, plus the typing time
        onTriggered: pet.speech = "" }

    // ---------- Window size ----------
    readonly property real winW: 220 * size
    // 260 tall (was 200): room above the buddy for a speech box of up to ~8 lines;
    // with 200 a 4+ line box (long line, or narrow box near the screen edge) was cut at the top
    readonly property real winH: stageH * size
    readonly property real stageH: 260

    // ---------- Reactions (2026-12-09) ----------
    // A short-lived face: "dizzy" (spiral eyes), "love" (heart eyes), "surprised", "shy" (blush).
    property string face: ""
    Timer { id: faceOff; onTriggered: pet.face = "" }
    function setFace(f, ms) { face = f; if (ms > 0) { faceOff.interval = ms; faceOff.restart() } else faceOff.stop() }
    function react(lines, glyph) {
        awakeUntil = Math.max(awakeUntil, Date.now() + 60000);
        now = Date.now(); lastMove = Date.now();
        if (lines) { speech = pick(lines); hush.restart() }
        if (glyph) { burstGlyph = glyph; burstAnim.restart() }
    }
    readonly property var petLines: ["Purrr~", "More pets please!", "Best. Human. Ever.", "Oh yes, right there.",
        "I'm melting... in a good way.", "Pets received. Happiness: 200%.", "*happy noises*", "You have magic hands."]
    readonly property var sleepyPetLines: ["Mmm... five more pets.", "Zzz... purr... zzz.", "*sleepy wiggle*"]
    readonly property var dizzyLines: ["Too many boops! Boop overflow!", "The room is spinning... wheee...",
        "I see stars. Five of them. Pretty.", "Okay okay! I'm awake!", "Error 418: I'm a dizzy teapot."]
    readonly property var spinLines: ["Wheee!", "Spin me right round!", "Again! Again!", "I'm a tornado!"]
    readonly property var shyLines: ["Hey! That's my private click!", "Eep! Don't look at me like that.", "*blushes in pixels*",
        "You can't right-click a buddy! ...Can you?", "Context menu? I AM the context."]
    readonly property var squishLines: ["Squiiish!", "Mmmph! I'm a pancake!", "Squeeze accepted."]
    readonly property var boingLines: ["Boing!", "Unsquished! Thanks.", "Am I a stress ball now?"]

    // clicked many times in a row -> dizzy
    property var clickTimes: []
    function clicked() {
        const t = Date.now();
        clickTimes = clickTimes.filter(x => t - x < 3000).concat([t]);
        if (clickTimes.length >= 5) {
            clickTimes = [];
            setFace("dizzy", 3200); spin.restart();
            react(dizzyLines, "✦");
            return true;
        }
        return false;
    }
    // mouse rubbed back and forth over it (not pressed) -> loves it
    property real rubLastX: -1
    property int rubDir: 0
    property var rubTurns: []
    property real lovedAt: 0
    function rubbed(x) {
        if (rubLastX < 0) { rubLastX = x; return }
        const dx = x - rubLastX;
        if (Math.abs(dx) < 3) return;
        rubLastX = x;
        const d = dx > 0 ? 1 : -1;
        if (rubDir !== 0 && d !== rubDir) {
            const t = Date.now();
            rubTurns = rubTurns.filter(x => t - x < 1500).concat([t]);
            if (rubTurns.length >= 4 && t - lovedAt > 5000) {
                rubTurns = []; lovedAt = t;
                const sleepy = asleep;
                setFace("love", 2800); hop.restart();
                react(sleepy ? sleepyPetLines : petLines, "♥");
            }
        }
        rubDir = d;
    }
    // scroll wheel over it -> spins; keep going -> dizzy
    property var spinTimes: []
    function wheeled() {
        if (spin.running || bigJump.running) return;
        const t = Date.now();
        spinTimes = spinTimes.filter(x => t - x < 5000).concat([t]);
        spin.restart();
        if (spinTimes.length >= 4) { spinTimes = []; setFace("dizzy", 3000); react(dizzyLines, "✦") }
        else react(spinTimes.length === 1 ? spinLines : null, "✦");
    }
    // right-click -> shy
    function rightClicked() { setFace("shy", 2600); react(shyLines, "♥") }
    // press and hold -> squish; let go -> boing
    property bool squished: false
    function squishStart() { squished = true; squish.restart(); react(squishLines, null) }
    function squishEnd() { squished = false; unsquish.restart(); hop.restart(); react(boingLines, "✦") }

    // internet / homelab gone or back (only hosts that know them; desk-buddy doesn't)
    property bool netLost: false
    property bool hlLost: false
    Timer {
        id: netConfirm; interval: 5000
        onTriggered: if (pet.shell.netName === "" && !pet.netLost) {
            pet.netLost = true;
            if (pet.live && pet.shown) { pet.setFace("surprised", 3000); pet.react(["Uh oh, the internet ran away!", "No internet? Who unplugged the spicy air?"], null) }
        }
    }
    Connections {
        target: pet.shell
        ignoreUnknownSignals: true
        function onNetNameChanged() {
            if (!pet.settled) return;
            if (pet.shell.netName === "") netConfirm.restart();
            else if (pet.netLost) {
                pet.netLost = false;
                if (pet.live && pet.shown) pet.react(["Internet's back! Phew.", "The spicy air is back!"], "✦");
            }
        }
        function onHlOnlineChanged() {
            if (!pet.settled || !pet.shell.hlEnabled) return;
            if (!pet.shell.hlOnline && !pet.hlLost) {
                pet.hlLost = true;
                if (pet.live && pet.shown) pet.react(["Homelab went quiet... is it napping?", "Homelab isn't answering. Rude."], null);
            } else if (pet.shell.hlOnline && pet.hlLost) {
                pet.hlLost = false;
                if (pet.live && pet.shown) pet.react(["Homelab's back! Hi, homelab!", "Homelab woke up! Yay!"], "♥");
            }
        }
    }

    function greeting() {
        const h = new Date().getHours();
        return h < 5 ? "Still up?" : h < 12 ? "Good morning!" : h < 17 ? "Good afternoon!" : h < 22 ? "Good evening!" : "Getting late...";
    }
    function talk() {
        const wasAsleep = pet.asleep;
        pet.awakeUntil = Date.now() + 90000;
        pet.now = Date.now();
        let line;
        if (wasAsleep) {
            line = pick(["...five more minutes.", "Zzz... huh? I was awake!", "*yawn* I was resting my eyes.", "Mmh... was I snoring? I wasn't snoring."]);
        } else {
            const t = Math.round(shell.cpuTemp);
            const fun = ["Boop!", "Hey, that's my nose! Probably.", "Hehe, again!", "You found my secret button!",
                         "Pet accepted. +10 happiness.", "That tickles! Do it again!",
                         "Is that a treat? No? ...Still love you.", "Ow! Just kidding. Boop back!",
                         "*squeaks like a toy*", "Achievement unlocked: buddy poker.", "Again! Again!",
                         "I'm telling everyone you booped me."];
            // a random kind of line (never the same kind twice in a row), then a fresh line of that kind
            const kinds = pet.bedtime ? ["status", "fun", "cute", "funny", "bedtime", "bedtime"] : ["status", "fun", "cute", "funny", "cute", "funny"];
            let k;
            do { k = kinds[Math.floor(Math.random() * kinds.length)] } while (k === pet.lastKind);
            pet.lastKind = k;
            if (k === "status") {
                const st = [greeting()];
                if (t > 0) st.push(t >= 85 ? "It's " + t + " °C in here!" : t >= 70 ? "CPU at " + t + " °C. Getting warm." : "CPU at " + t + " °C. Cosy.");
                if (shell.batPct > 0) st.push("Battery " + shell.batPct + "%" + (shell.batStatus === "Charging" ? ", charging." : shell.batStatus === "Discharging" ? ", on battery." : ", plugged in."));
                line = pick(st);
            } else {
                line = pick(k === "fun" ? fun : k === "cute" ? cuteLines : k === "bedtime" ? bedtimeLines : funnyLines);
            }
        }
        pet.speech = line;
        hush.restart();
        if (!spin.running && !dance.running && !bigJump.running) hop.restart();
    }

    // ---------- Window ----------
    PanelWindow {
        id: win
        visible: pet.enabled && pet.shown && (!pet.locked || pet.stayWhenLocked)
        screen: Quickshell.screens[0]

        WlrLayershell.layer: pet.shell.preview ? WlrLayer.Overlay : WlrLayer.Bottom
        WlrLayershell.namespace: "desk-pet"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        exclusionMode: pet.onKde ? ExclusionMode.Normal : ExclusionMode.Ignore   // KDE: stand on the panel, not behind it
        color: "transparent"
        mask: Region { item: hitBox }    // only the creature takes clicks, the rest passes through

        anchors { left: true; bottom: true }
        margins { left: pet.posLeft; bottom: pet.posBottom }
        implicitWidth: pet.winW
        implicitHeight: pet.winH

        // where clicks land (window coordinates, so scaled by hand)
        Item {
            id: hitBox
            x: (body.x - 4) * pet.size
            y: (body.y - 12) * pet.size
            width: (body.width + 8) * pet.size
            height: (body.height + 16) * pet.size
        }

        // centre of the face in screen coordinates, for the eyes
        readonly property real faceX: pet.posLeft + (body.x + body.width / 2) * pet.size
        readonly property real faceY: (screen ? screen.height : 1080) - pet.posBottom - pet.winH + (body.y + bodyShift.y + 34) * pet.size
        readonly property real dx: pet.cursorX - faceX
        readonly property real dy: pet.cursorY - faceY
        readonly property real dist: Math.max(1, Math.sqrt(dx * dx + dy * dy))
        readonly property real reach: pet.cursorX < 0 ? 0 : Math.min(1, dist / 160)
        readonly property real lookX: pet.lookForce ? pet.lookO : walk.running ? pet.walkDir * 0.8 : pet.atWork ? 0 : pet.mood === "sad" || !pet.watching ? 0 : dx / dist * reach
        readonly property real lookY: pet.lookForce ? -0.15 : pet.atWork ? 0.9 : pet.mood === "sad" ? 0.8 : !pet.watching ? 0 : dy / dist * reach

        Item {
        id: stage
        width: 220; height: pet.stageH
        scale: pet.size
        transformOrigin: Item.TopLeft
        opacity: pet.fadeIn ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: pet.fadeIn ? 220 : 320; easing.type: Easing.InOutQuad } }

        // ----- speech bubble: game-style dialog box -----
        // A rounded box with a "Buddy" name tag on its top edge; the line types out
        // letter by letter and a small ▼ bobs in the corner once it is all there.
        Item {
            id: bubble
            // Room the bubble may use, in stage units: it must stay inside the buddy's own
            // window (anything outside is cut off), on screen at the left edge, and (niri)
            // clear of a lone window floating in the middle. Narrower room = more lines.
            readonly property real centre: body.x + body.width / 2
            readonly property real roomLeft: Math.max(4, -pet.posLeft / pet.size + 6)
            readonly property real roomRight: pet.loneLeft < 0 ? 216
                : Math.min(216, (pet.loneLeft - 14 - pet.posLeft) / pet.size)
            // centred on the buddy: as wide as the nearer side allows (more lines when tight);
            // only a box narrower than 92 would have to slide sideways instead
            readonly property real room: Math.max(92, 2 * Math.min(centre - roomLeft, roomRight - centre))
            // the same for a given window position (used to size the box once per line)
            function roomAt(pl) {
                const l = Math.max(4, -pl / pet.size + 6);
                const r = pet.loneLeft < 0 ? 216 : Math.min(216, (pet.loneLeft - 14 - pl) / pet.size);
                return Math.max(92, 2 * Math.min(centre - l, r - centre));
            }
            // Width is fixed when a line starts and kept until the next one, so the box never
            // resizes or re-wraps while the buddy moves. If it is walking, it is sized for
            // the tighter of here and where it is going (e.g. its bed at the screen edge).
            property real boxWidth: 92
            function fit() {
                let r = roomAt(pet.posLeft);
                if (walk.running) r = Math.min(r, roomAt(pet.walkTo));
                // +4 px slack: the half-typed line (rest drawn see-through) measures a hair wider
                boxWidth = Math.max(92, Math.min(204, r, sizer.implicitWidth + 30));
                // height: the tallest the text gets at any point while typing, fixed for this line
                let h = 0;
                for (let t = 0; t <= line.length; t++) { typed = t; h = Math.max(h, textBox.height) }
                typed = 0;
                textH = h;
            }
            property real textH: 16
            // horizontal shift from the buddy's centre, keeping the bubble inside the room
            readonly property real nudge: Math.max(roomLeft + width / 2, Math.min(roomRight - width / 2, centre)) - centre
            x: centre + nudge - width / 2
            anchors.bottom: body.top
            anchors.bottomMargin: 16
            width: boxWidth
            height: textH + 24

            // the line stays in the box while it fades out
            property string line: ""
            property int typed: 0
            readonly property bool done: typed >= line.length
            Connections {
                target: pet
                function onSpeechChanged() { if (pet.speech !== "") { bubble.line = pet.speech; bubble.typed = 0; bubble.fit() } }
            }
            Timer {
                interval: 24; repeat: true
                running: pet.live && pet.speech !== "" && !bubble.done
                onTriggered: bubble.typed = Math.min(bubble.line.length, bubble.typed + 1)
            }
            function esc(t) { return t.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;") }

            opacity: pet.speech !== "" ? 1 : 0
            scale: pet.speech !== "" ? 1 : 0.7
            transformOrigin: Item.Bottom
            Behavior on opacity { NumberAnimation { duration: 180 } }
            Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }

            readonly property color fill: Qt.alpha(pet.shell.surface, 0.94)
            readonly property color edge: Qt.tint(pet.shell.surface, Qt.alpha(pet.shell.primary, 0.75))

            // tail: only its lower half, below the box
            Item {
                id: tail
                width: 18; height: 10; clip: true
                x: Math.max(14, Math.min(parent.width - 14, parent.width / 2 - bubble.nudge)) - width / 2
                y: parent.height - 1.5
                Rectangle {
                    width: 12; height: 12; rotation: 45
                    x: (parent.width - width) / 2; y: -width / 2
                    color: bubble.fill
                    border.width: 1.5; border.color: bubble.edge
                }
            }
            Rectangle {
                id: box
                width: parent.width; height: parent.height
                radius: 10
                color: bubble.fill
                border.width: 1.5; border.color: bubble.edge
            }
            // gap in the box's bottom edge where the tail joins
            Rectangle {
                x: tail.x + 4; width: tail.width - 8; height: 2
                y: parent.height - 2
                color: bubble.fill
            }
            // name tag on the top edge
            Rectangle {
                x: 10; y: -7
                width: tagText.implicitWidth + 14; height: 15; radius: 7.5
                color: bubble.edge
                Text {
                    id: tagText
                    anchors.centerIn: parent
                    text: "Buddy"
                    font.family: "Rubik"; font.pixelSize: 9; font.weight: Font.Bold
                    font.letterSpacing: 0.6
                    color: pet.shell.surface
                }
            }
            // full line, invisible: sets the box size so it does not grow while typing
            Text {
                id: sizer
                visible: false
                text: bubble.line
                font: textBox.font
            }
            Text {
                id: textBox
                x: 12; y: 13
                width: bubble.width - 24   // 2 px into the padding: same wrap whether half or fully typed
                // typed part, then the rest in see-through colour so lines wrap as they will at the end
                textFormat: Text.StyledText
                text: bubble.esc(bubble.line.substring(0, bubble.typed)) + "<font color=\"#00000000\">"
                      + bubble.esc(bubble.line.substring(bubble.typed)) + "</font>"
                wrapMode: Text.WordWrap
                lineHeight: 1.05
                font.family: "Rubik"; font.pixelSize: 13
                color: pet.shell.fg
            }
            // "more" marker once the line is all there
            Text {
                id: more
                text: "▼"
                font.pixelSize: 7
                color: bubble.edge
                x: bubble.width - 14
                y: bubble.height - 11 + bob
                property real bob: 0
                opacity: bubble.done ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 150 } }
                SequentialAnimation on bob {
                    running: bubble.done && pet.speech !== "" && pet.live
                    loops: Animation.Infinite
                    NumberAnimation { to: 2; duration: 380; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 0; duration: 380; easing.type: Easing.InOutSine }
                }
            }
        }

        // ----- shadow on the "ground" -----
        Rectangle {
            anchors.horizontalCenter: body.horizontalCenter
            y: body.y + body.height - 5
            width: 74 - Math.abs(bodyShift.y) * 0.9
            height: 10
            radius: 5
            color: Qt.alpha("#000000", 0.28)
        }

        // ----- the creature -----
        Item {
            id: body
            width: 100; height: 88
            x: (stage.width - width) / 2
            y: stage.height - height - 12
            transform: [
                Scale { id: bodySquash; origin.x: 50; origin.y: 88 },
                Rotation { id: bodyRot; origin.x: 50; origin.y: 48 },
                Rotation {      // curious: head tilt
                    origin.x: 50; origin.y: 88
                    angle: pet.curious ? -11 : 0
                    Behavior on angle { NumberAnimation { duration: 260; easing.type: Easing.OutBack } }
                },
                Translate { id: bodyShift; y: 0 }
            ]

            Item { id: hit; anchors.fill: parent; anchors.margins: -4 }

            // --- entrance: pops up out of the ground, wobbles, hops, sparkles and says hi ---
            SequentialAnimation {
                id: enter
                ScriptAction { script: { pet.sink = 104; bodySquash.xScale = 1; bodySquash.yScale = 1; bodyRot.angle = 0; bodyShift.y = 0 } }
                PauseAnimation { duration: 120 }
                // peeks over the edge, has a look, then climbs out
                NumberAnimation { target: pet; property: "sink"; to: 40; duration: 380; easing.type: Easing.OutBack }
                PauseAnimation { duration: 1000 }
                NumberAnimation { target: pet; property: "sink"; to: 0; duration: 440; easing.type: Easing.OutBack; easing.overshoot: 2.2 }
                ScriptAction {
                    script: {
                        const hi = ["Hi!", "Peekaboo!", "Ta-da!", "Miss me?", "Did someone say snacks?", "*pops out* Surprise!", "Reporting for cute duty!", "Hello hello hello!"];
                        const back = Date.now() - pet.unlockedAt < 20000;   // just unlocked
                        pet.unlockedAt = 0;
                        pet.speech = back ? pet.welcomeLine() : pet.backFromBusy ? "Phew! All calm again."
                                   : pet.pick(hi);
                        pet.backFromBusy = false;
                        hush.restart();
                        pet.burstGlyph = "✦";
                        burstAnim.restart();
                        pet.wave();
                    }
                }
                ParallelAnimation {
                    SequentialAnimation {
                        NumberAnimation { target: bodyShift; property: "y"; to: -30; duration: 180; easing.type: Easing.OutQuad }
                        NumberAnimation { target: bodyShift; property: "y"; to: 0; duration: 420; easing.type: Easing.OutBounce }
                    }
                    SequentialAnimation {
                        NumberAnimation { target: bodyRot; property: "angle"; to: -10; duration: 150 }
                        NumberAnimation { target: bodyRot; property: "angle"; to: 10; duration: 200 }
                        NumberAnimation { target: bodyRot; property: "angle"; to: 0; duration: 250; easing.type: Easing.OutBack }
                    }
                }
            }
            // --- exit: ducks back into the ground ---
            ParallelAnimation {
                id: leave
                NumberAnimation { target: bodySquash; property: "yScale"; to: 0; duration: 300; easing.type: Easing.InBack }
                NumberAnimation { target: bodySquash; property: "xScale"; to: 0.5; duration: 300; easing.type: Easing.InQuad }
            }

            // --- tricks ---
            ParallelAnimation {
                id: spin
                SequentialAnimation {
                    NumberAnimation { target: bodyShift; property: "y"; to: -34; duration: 260; easing.type: Easing.OutQuad }
                    NumberAnimation { target: bodyShift; property: "y"; to: 0; duration: 440; easing.type: Easing.OutBounce }
                }
                NumberAnimation { target: bodyRot; property: "angle"; from: 0; to: 360; duration: 560; easing.type: Easing.InOutQuad }
            }
            SequentialAnimation {
                id: dance
                loops: 3
                ParallelAnimation {
                    NumberAnimation { target: bodyRot; property: "angle"; to: -14; duration: 170; easing.type: Easing.InOutQuad }
                    NumberAnimation { target: bodyShift; property: "y"; to: -9; duration: 170 }
                }
                ParallelAnimation {
                    NumberAnimation { target: bodyRot; property: "angle"; to: 14; duration: 340; easing.type: Easing.InOutQuad }
                    SequentialAnimation {
                        NumberAnimation { target: bodyShift; property: "y"; to: 0; duration: 170 }
                        NumberAnimation { target: bodyShift; property: "y"; to: -9; duration: 170 }
                    }
                }
                ParallelAnimation {
                    NumberAnimation { target: bodyRot; property: "angle"; to: 0; duration: 170; easing.type: Easing.InOutQuad }
                    NumberAnimation { target: bodyShift; property: "y"; to: 0; duration: 170 }
                }
            }
            SequentialAnimation {
                id: bigJump
                ParallelAnimation {     // crouch
                    NumberAnimation { target: bodySquash; property: "yScale"; to: 0.68; duration: 230; easing.type: Easing.OutQuad }
                    NumberAnimation { target: bodySquash; property: "xScale"; to: 1.22; duration: 230; easing.type: Easing.OutQuad }
                }
                ParallelAnimation {     // launch
                    NumberAnimation { target: bodySquash; property: "yScale"; to: 1.18; duration: 120 }
                    NumberAnimation { target: bodySquash; property: "xScale"; to: 0.88; duration: 120 }
                    NumberAnimation { target: bodyShift; property: "y"; to: -74; duration: 330; easing.type: Easing.OutQuad }
                }
                ParallelAnimation {     // fall and land
                    NumberAnimation { target: bodyShift; property: "y"; to: 0; duration: 300; easing.type: Easing.InQuad }
                    NumberAnimation { target: bodySquash; property: "yScale"; to: 1; duration: 300 }
                    NumberAnimation { target: bodySquash; property: "xScale"; to: 1; duration: 300 }
                }
                ParallelAnimation {
                    NumberAnimation { target: bodySquash; property: "yScale"; to: 0.8; duration: 90 }
                    NumberAnimation { target: bodySquash; property: "xScale"; to: 1.14; duration: 90 }
                }
                ParallelAnimation {
                    NumberAnimation { target: bodySquash; property: "yScale"; to: 1; duration: 260; easing.type: Easing.OutBack }
                    NumberAnimation { target: bodySquash; property: "xScale"; to: 1; duration: 260; easing.type: Easing.OutBack }
                }
            }
            ParallelAnimation {
                id: walk
                onRunningChanged: if (!running) pet.bedWalk = false     // arrived (or stopped): now it may lie down
                NumberAnimation { target: pet; property: "posLeft"; to: pet.walkTo; duration: pet.walkMs; easing.type: Easing.InOutSine }
                SequentialAnimation {
                    NumberAnimation { target: bodyRot; property: "angle"; to: pet.walkDir * 9; duration: 200 }
                    SequentialAnimation {
                        loops: Math.max(1, Math.round(pet.walkMs / 400) - 1)
                        NumberAnimation { target: bodyShift; property: "y"; to: -10; duration: 200; easing.type: Easing.OutQuad }
                        NumberAnimation { target: bodyShift; property: "y"; to: 0; duration: 200; easing.type: Easing.InQuad }
                    }
                    NumberAnimation { target: bodyRot; property: "angle"; to: 0; duration: 200 }
                }
            }

            // little symbols that fly out (sparkles, notes, hearts)
            Repeater {
                model: 7
                Text {
                    required property int index
                    readonly property real angle: Math.PI * (1.08 + index * 0.14)      // a fan above the head
                    readonly property real reachPx: 58 + (index % 3) * 16
                    visible: pet.burst > 0
                    text: pet.burstGlyph
                    font.pixelSize: 15 + (index % 3) * 5
                    color: index % 2 ? pet.accentColor : pet.bodyColor
                    style: Text.Outline; styleColor: Qt.alpha("#000000", 0.35)
                    x: 50 - width / 2 + Math.cos(angle) * reachPx * pet.burst
                    y: 30 + Math.sin(angle) * reachPx * pet.burst
                    opacity: 1 - pet.burst * pet.burst
                    scale: 0.5 + pet.burst * 0.9
                    rotation: pet.burst * (index % 2 ? 140 : -140)
                }
            }

            // press and hold: squish down; let go: boing back
            ParallelAnimation {
                id: squish
                NumberAnimation { target: bodySquash; property: "yScale"; to: 0.72; duration: 260; easing.type: Easing.OutQuad }
                NumberAnimation { target: bodySquash; property: "xScale"; to: 1.22; duration: 260; easing.type: Easing.OutQuad }
            }
            ParallelAnimation {
                id: unsquish
                NumberAnimation { target: bodySquash; property: "yScale"; to: 1; duration: 520; easing.type: Easing.OutElastic }
                NumberAnimation { target: bodySquash; property: "xScale"; to: 1; duration: 520; easing.type: Easing.OutElastic }
            }
            // hop when clicked
            SequentialAnimation {
                id: hop
                NumberAnimation { target: bodyShift; property: "y"; to: -26; duration: 170; easing.type: Easing.OutQuad }
                NumberAnimation { target: bodyShift; property: "y"; to: 0; duration: 380; easing.type: Easing.OutBounce }
            }
            // a small hop of its own now and then
            Timer {
                interval: 45000; running: pet.live && !pet.asleep; repeat: true
                onTriggered: if (Math.random() < 0.6) hop.restart()
            }

            // everything of the creature itself sits in here, so it can sink behind an edge (peek)
            Item {
                x: -40; y: -60; width: 180; height: 148
                clip: pet.sink > 0
              Item {
                id: critter
                x: 40; y: 60 + pet.sink
                width: 100; height: 88

                // feet
                Repeater {
                    model: 2
                    Rectangle {
                        required property int index
                        width: 24; height: 14; radius: 7
                        x: (index === 0 ? 20 : 56) + Math.cos(pet.stepPhase + index * Math.PI) * 5 * pet.walkDir * (walk.running ? 1 : 0)
                        y: body.height - 12 - Math.max(0, Math.sin(pet.stepPhase + index * Math.PI)) * 7
                        color: pet.footColor
                        opacity: pet.asleep ? 0 : 1
                        Behavior on opacity { NumberAnimation { duration: 300 } }
                    }
                }

                // ears
                Repeater {
                    model: 2
                    Rectangle {
                        required property int index
                        width: 22; height: 30; radius: 11
                        x: index === 0 ? 12 : 66
                        y: pet.asleep ? 26 : pet.hovered ? -12 : -8
                        rotation: (index === 0 ? -1 : 1) * (pet.asleep ? 38 : pet.mood === "sad" ? 30 : 14)
                        color: pet.bodyColor
                        Behavior on y { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }
                        Behavior on rotation { NumberAnimation { duration: 260; easing.type: Easing.OutBack } }
                        Rectangle {
                            anchors.centerIn: parent
                            width: 10; height: 16; radius: 5
                            color: Qt.alpha(pet.accentColor, 0.8)
                        }
                    }
                }

                // arm: comes up to wave
                Rectangle {
                    id: arm
                    width: 17; height: 38; radius: 8.5
                    x: 84; y: 18
                    color: pet.bodyColor
                    border.width: 1; border.color: Qt.alpha("#000000", 0.18)
                    transformOrigin: Item.Bottom
                    opacity: pet.waving ? 1 : 0
                    rotation: 30
                    Behavior on opacity { NumberAnimation { duration: 160 } }
                    SequentialAnimation on rotation {
                        running: pet.waving
                        loops: Animation.Infinite
                        NumberAnimation { to: 58; duration: 190; easing.type: Easing.InOutSine }
                        NumberAnimation { to: 26; duration: 190; easing.type: Easing.InOutSine }
                    }
                }
                Text {      // little motion marks next to the waving hand
                    text: "))"
                    x: 108; y: 2; rotation: -35
                    font.family: "Rubik"; font.weight: Font.Bold; font.pixelSize: 15
                    color: Qt.lighter(pet.bodyColor, 1.25)
                    opacity: pet.waving ? 0.9 : 0
                    Behavior on opacity { NumberAnimation { duration: 160 } }
                }

                // torso, with a slow breathing motion; asleep it lies down flat
                Rectangle {
                    id: torso
                    property real lie: pet.asleep ? 1 : 0
                    Behavior on lie { NumberAnimation { duration: 500; easing.type: Easing.InOutQuad } }
                    width: 100 + 18 * lie; height: 80 - 28 * lie
                    x: -9 * lie
                    y: 4 + 34 * lie      // lying down it rests on the ground, where its feet were
                    radius: 38 - 12 * lie
                    color: pet.bodyColor
                    border.width: 1
                    border.color: Qt.alpha("#000000", 0.18)
                    transformOrigin: Item.Bottom
                    // Breathing redraws the screen every frame, so it only runs while something
                    // is going on (just appeared, talking, hovered, moving, a trick); when all is
                    // quiet it eases back to rest and the buddy just blinks now and then.
                    SequentialAnimation {
                        id: breathe
                        loops: Animation.Infinite
                        NumberAnimation { target: torso; property: "scale"; to: 1.035; duration: pet.asleep ? 2200 : 1300; easing.type: Easing.InOutSine }
                        NumberAnimation { target: torso; property: "scale"; to: 1.0; duration: pet.asleep ? 2200 : 1300; easing.type: Easing.InOutSine }
                    }
                    NumberAnimation { id: breatheRest; target: torso; property: "scale"; to: 1.0; duration: 700; easing.type: Easing.OutSine }
                    readonly property bool breathing: pet.live && !pet.saver && pet.busyLook
                    onBreathingChanged: {
                        if (breathing) { breatheRest.stop(); breathe.restart() }
                        else { breathe.stop(); breatheRest.restart() }
                    }
                    Component.onCompleted: if (breathing) breathe.restart()

                    // belly
                    Rectangle {
                        width: 56; height: 34; radius: 17
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 44
                        color: Qt.alpha("#ffffff", 0.16)
                        opacity: 1 - torso.lie
                    }

                    // eyes
                    Repeater {
                        model: 2
                        Rectangle {
                            id: eye
                            required property int index
                            readonly property bool closed: pet.blink || pet.winkEye === index
                            // a drawn line instead of an eye: 1 = happy arch, 2 = asleep
                            readonly property int line: pet.asleep ? 2 : pet.face === "dizzy" ? 3 : pet.face === "love" ? 4
                                : pet.face === "shy" || (pet.mood === "happy" && pet.winkEye !== index) ? 1 : 0
                            onLineChanged: lid.requestPaint()
                            width: 22; height: 26; radius: 11
                            x: (index === 0 ? 20 : 58) + (index === 0 ? 2 : 16) * torso.lie
                            y: 18 - 5 * torso.lie
                            color: line ? "transparent" : "#ffffff"
                            transform: Scale {
                                origin.y: 15
                                yScale: eye.closed && !eye.line ? 0.1 : pet.face === "surprised" ? 1.2 : pet.mood === "talk" ? 1.08 : 1
                                Behavior on yScale { NumberAnimation { duration: 90 } }
                            }
                            Canvas {
                                id: lid
                                anchors.fill: parent
                                visible: eye.line > 0
                                onPaint: {
                                    const c = getContext("2d"); c.reset();
                                    c.lineWidth = 2.8; c.lineCap = "round"; c.strokeStyle = "#16161a";
                                    c.beginPath();
                                    if (eye.line === 3) {            // dizzy: a spiral
                                        c.lineWidth = 2.2;
                                        for (let a = 0; a <= Math.PI * 5; a += 0.25) {
                                            const r = 1 + a * 0.55, px = 11 + Math.cos(a) * r, py = 13 + Math.sin(a) * r;
                                            if (a === 0) c.moveTo(px, py); else c.lineTo(px, py);
                                        }
                                        c.stroke();
                                    } else if (eye.line === 4) {     // in love: a heart
                                        c.fillStyle = "#ff5c8a";
                                        c.moveTo(11, 22);
                                        c.bezierCurveTo(-2, 13, 3, 2, 11, 9);
                                        c.bezierCurveTo(19, 2, 24, 13, 11, 22);
                                        c.fill();
                                    } else {
                                        if (eye.line === 2) { c.moveTo(3, 12); c.quadraticCurveTo(11, 21, 19, 12) }
                                        else { c.moveTo(3, 17); c.quadraticCurveTo(11, 4, 19, 17) }
                                        c.stroke();
                                    }
                                }
                            }
                            Rectangle {   // pupil
                                width: 11; height: 11; radius: 5.5
                                visible: !eye.closed && !eye.line
                                x: (parent.width - width) / 2 + win.lookX * 4.5
                                y: (parent.height - height) / 2 + win.lookY * 5.5
                                color: "#16161a"
                                Behavior on x { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                                Behavior on y { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                                Rectangle { width: 4; height: 4; radius: 2; x: 2; y: 1.5; color: "#ffffff" }
                            }
                        }
                    }

                    // cheeks
                    Repeater {
                        model: 2
                        Rectangle {
                            required property int index
                            width: 14; height: 8; radius: 4
                            x: (index === 0 ? 10 : 76) + (index === 0 ? 0 : 18) * torso.lie
                            y: 46 - 16 * torso.lie
                            color: pet.hot ? "#ff6b5e" : pet.face === "shy" || pet.face === "love" ? "#ff7a9a" : pet.accentColor
                            opacity: pet.hot || pet.face === "shy" || pet.face === "love" ? 0.95
                                   : pet.hovered || pet.mood === "talk" || pet.winkEye >= 0 ? 0.9 : 0.45
                            Behavior on opacity { NumberAnimation { duration: 200 } }
                        }
                    }

                    // mouth
                    Canvas {
                        id: mouth
                        width: 26; height: 16
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 46 - 16 * torso.lie
                        property string mood: pet.mood
                        onMoodChanged: requestPaint()
                        onPaint: {
                            const ctx = getContext("2d");
                            ctx.reset();
                            ctx.lineWidth = 2.4;
                            ctx.lineCap = "round";
                            ctx.strokeStyle = "#16161a";
                            ctx.fillStyle = "#16161a";
                            ctx.beginPath();
                            if (mood === "talk") {                 // open mouth
                                ctx.ellipse(8, 2, 10, 11);
                                ctx.fill();
                            } else if (mood === "happy") {         // big smile
                                ctx.moveTo(3, 3); ctx.quadraticCurveTo(13, 17, 23, 3);
                                ctx.stroke();
                            } else if (mood === "sad") {           // frown
                                ctx.moveTo(5, 11); ctx.quadraticCurveTo(13, 2, 21, 11);
                                ctx.stroke();
                            } else if (mood === "hot") {           // wobbly
                                ctx.moveTo(4, 7); ctx.quadraticCurveTo(8, 2, 13, 7); ctx.quadraticCurveTo(18, 12, 22, 7);
                                ctx.stroke();
                            } else if (mood === "dizzy") {         // wavy
                                ctx.moveTo(3, 7); ctx.quadraticCurveTo(7, 1, 11, 7); ctx.quadraticCurveTo(15, 13, 19, 7); ctx.quadraticCurveTo(21, 4, 23, 7);
                                ctx.stroke();
                            } else if (mood === "love") {          // big smile
                                ctx.moveTo(3, 3); ctx.quadraticCurveTo(13, 17, 23, 3);
                                ctx.stroke();
                            } else if (mood === "surprised") {     // little "o", filled
                                ctx.ellipse(8, 1, 10, 13);
                                ctx.fill();
                            } else if (mood === "shy") {           // tiny wobbly smile
                                ctx.moveTo(8, 5); ctx.quadraticCurveTo(11, 9, 13, 6); ctx.quadraticCurveTo(15, 9, 18, 5);
                                ctx.stroke();
                            } else if (mood === "sleep") {         // small "o"
                                ctx.ellipse(10, 4, 6, 6);
                                ctx.stroke();
                            } else {                               // small smile
                                ctx.moveTo(7, 4); ctx.quadraticCurveTo(13, 11, 19, 4);
                                ctx.stroke();
                            }
                        }
                    }
                }

              }
            }

            // peek: the edge it looks over, with its paws on it
            Item {
                opacity: pet.sink > 12 && enter.running ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 140 } }
                Rectangle { x: -12; y: 85; width: 124; height: 3; radius: 1.5; color: Qt.alpha("#000000", 0.45) }
                Repeater {
                    model: 2
                    Rectangle {
                        required property int index
                        x: index === 0 ? 12 : 66; y: 75; width: 22; height: 13; radius: 6.5
                        color: Qt.lighter(pet.bodyColor, 1.12)
                        border.width: 1; border.color: Qt.alpha("#000000", 0.18)
                    }
                }
            }

            // working: a little laptop, paws on either side
            Item {
                id: desk
                width: 100; height: 88
                transformOrigin: Item.Bottom
                scale: pet.atWork ? 1 : 0
                Behavior on scale { NumberAnimation { duration: 240; easing.type: Easing.OutBack } }
                Rectangle {
                    x: 27; y: 50; width: 46; height: 34; radius: 5
                    color: "#2b2f37"
                    border.width: 1; border.color: Qt.alpha("#ffffff", 0.18)
                    Text {
                        anchors.centerIn: parent
                        text: "△"; font.pixelSize: 17; color: Qt.alpha("#ffffff", 0.75)
                    }
                }
                Repeater {
                    model: 2
                    Rectangle {
                        required property int index
                        x: index === 0 ? 13 : 69; y: 74; width: 18; height: 12; radius: 6
                        color: Qt.lighter(pet.bodyColor, 1.12)
                        border.width: 1; border.color: Qt.alpha("#000000", 0.18)
                    }
                }
            }

            // curious: a question mark pops up
            Text {
                text: "?"
                x: 88; y: -30
                font.family: "Rubik"; font.weight: Font.Bold; font.pixelSize: 26
                color: Qt.lighter(pet.bodyColor, 1.25)
                style: Text.Outline; styleColor: Qt.alpha("#000000", 0.35)
                transformOrigin: Item.Bottom
                scale: pet.curious ? 1 : 0
                rotation: 12
                Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }
            }

            // walking: the feet step, and little marks trail behind
            NumberAnimation {
                target: pet; property: "stepPhase"; from: 0; to: Math.PI * 2; duration: 400
                loops: Animation.Infinite
                running: walk.running
                onRunningChanged: if (!running) pet.stepPhase = 0
            }
            Row {
                spacing: 3
                x: pet.walkDir > 0 ? -22 : 106
                y: 66
                layoutDirection: pet.walkDir > 0 ? Qt.RightToLeft : Qt.LeftToRight
                opacity: walk.running ? 0.85 : 0
                Behavior on opacity { NumberAnimation { duration: 160 } }
                Repeater {
                    model: 3
                    Rectangle {
                        required property int index
                        width: 3; height: 13 - index * 3; radius: 1.5
                        anchors.bottom: parent.bottom
                        rotation: pet.walkDir * 24
                        color: Qt.lighter(pet.bodyColor, 1.25)
                    }
                }
            }

            // sweat drop when the CPU is hot
            Rectangle {
                visible: pet.hot && !pet.asleep
                width: 9; height: 13; radius: 4.5
                x: 88
                color: "#8fd3ff"
                SequentialAnimation on y {
                    running: pet.hot && !pet.asleep
                    loops: Animation.Infinite
                    NumberAnimation { from: 14; to: 40; duration: 900; easing.type: Easing.InQuad }
                    PauseAnimation { duration: 500 }
                }
            }

            // z z z while asleep
            Repeater {
                model: 3
                Text {
                    id: zed
                    required property int index
                    visible: pet.asleep
                    text: "z"
                    font.family: "Rubik"; font.weight: Font.Medium
                    font.pixelSize: 13 + index * 4
                    color: pet.shell.fg
                    x: 84 + index * 11
                    y: -index * 11
                    opacity: 0.8
                    SequentialAnimation {
                        // floats up for the first 20 s of a nap, then the z's just stay (no redraws)
                        running: pet.asleep && !pet.saver && pet.zzzFresh
                        loops: Animation.Infinite
                        onRunningChanged: if (!running) { zed.y = -zed.index * 11; zed.opacity = 0.8 }
                        PauseAnimation { duration: zed.index * 450 }
                        ParallelAnimation {
                            NumberAnimation { target: zed; property: "y"; from: 6 - zed.index * 12; to: -14 - zed.index * 12; duration: 1800 }
                            SequentialAnimation {
                                NumberAnimation { target: zed; property: "opacity"; from: 0; to: 0.9; duration: 500 }
                                NumberAnimation { target: zed; property: "opacity"; to: 0; duration: 1300 }
                            }
                        }
                        PauseAnimation { duration: (2 - zed.index) * 450 }
                    }
                }
            }

            // hover and click; rub = pet, right-click = shy, hold = squish, wheel = spin (no drag)
            MouseArea {
                id: petMouse
                anchors.fill: hit
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: Qt.PointingHandCursor
                property bool held: false
                Timer { id: holdTimer; interval: 650; onTriggered: { petMouse.held = true; pet.squishStart() } }
                onEntered: {
                    pet.hovered = true; pet.awakeUntil = Math.max(pet.awakeUntil, Date.now() + 20000);
                    pet.rubLastX = -1; pet.rubDir = 0; pet.rubTurns = [];
                    if (pet.burst === 0) { pet.burstGlyph = "♥"; burstAnim.restart() }
                }
                onExited: pet.hovered = false
                onWheel: wheel => pet.wheeled()
                onPressed: mouse => {
                    if (mouse.button === Qt.RightButton) { pet.rightClicked(); return }
                    held = false;
                    holdTimer.restart();
                }
                onPositionChanged: mouse => { if (!pressed) pet.rubbed(mouse.x) }
                onReleased: mouse => {
                    if (mouse.button !== Qt.LeftButton) return;
                    holdTimer.stop();
                    if (held) { held = false; pet.squishEnd() }
                    else if (!pet.clicked()) pet.talk();
                }
            }
        }
        }   // stage
    }
}
