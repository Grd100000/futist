pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// System readouts: CPU load + history, CPU temperature, memory, NVIDIA load + history/temp/VRAM, network.
Singleton {
    id: root

    property real cpu: 0          // 0..1
    property var cpuHistory: []   // last 12 samples
    property real cpuTemp: 0      // °C
    property real memUsedGiB: 0
    property real memTotalGiB: 0
    property real gpu: 0          // 0..1 (RTX 4070 Ti SUPER)
    property var gpuHistory: []   // last 12 samples
    property real gpuTemp: 0
    property real vramUsedMiB: 0
    property real vramTotalMiB: 0
    property string network: "--"
    property string networkType: ""

    property var _prev: null

    // /proc/stat, /proc/meminfo and the k10temp sensor, every 2 s, from one long-running shell
    Process {
        running: true
        command: ["sh", "-c",
            "T=; for h in /sys/class/hwmon/hwmon*; do [ \"$(cat $h/name)\" = k10temp ] && T=$h/temp1_input; done; " +
            "while :; do head -1 /proc/stat; grep -E '^(MemTotal|MemAvailable):' /proc/meminfo; " +
            "echo \"temp $(cat $T 2>/dev/null || echo 0)\"; echo end; sleep 2; done"]
        stdout: SplitParser {
            property var buf: []
            onRead: line => {
                if (line !== "end") { buf.push(line); return }
                root._parse(buf); buf = []
            }
        }
    }

    function _parse(lines) {
        let total = 0, avail = 0
        for (const l of lines) {
            const p = l.trim().split(/\s+/)
            if (p[0] === "cpu") {
                const v = p.slice(1).map(Number)
                const idle = v[3] + v[4], sum = v.reduce((a, b) => a + b, 0)
                if (root._prev) {
                    const dt = sum - root._prev.sum, di = idle - root._prev.idle
                    root.cpu = dt > 0 ? Math.max(0, Math.min(1, 1 - di / dt)) : 0
                    root.cpuHistory = root.cpuHistory.concat([root.cpu]).slice(-12)
                }
                root._prev = { sum: sum, idle: idle }
            } else if (p[0] === "MemTotal:") total = Number(p[1])
            else if (p[0] === "MemAvailable:") avail = Number(p[1])
            else if (p[0] === "temp") root.cpuTemp = Number(p[1]) / 1000
        }
        if (total > 0) {
            root.memTotalGiB = total / 1048576
            root.memUsedGiB = (total - avail) / 1048576
        }
    }

    // The one NVIDIA monitor for all of Futist: nvidia-smi in loop mode, a line every 2 s. Each line is also
    // published in $XDG_RUNTIME_DIR/futist-gpu (unix time,load %,°C,used MiB,total MiB)
    // for the keyboard's VRAM meter; read that, don't start another.
    // If it stops (driver update), it starts again after 10 s.
    property bool gpuDown: false
    Process {
        running: FutistConf.nvidia && !root.gpuDown     // hardware.gpu in futist.toml
        command: ["nvidia-smi", "--query-gpu=utilization.gpu,temperature.gpu,memory.used,memory.total",
                  "--format=csv,noheader,nounits", "-l", "2"]
        onExited: root.gpuDown = true
        stdout: SplitParser {
            onRead: line => {
                const p = line.split(",").map(s => Number(s.trim()))
                if (p.length < 4 || p.some(isNaN)) return
                root.gpu = p[0] / 100; root.gpuTemp = p[1]
                root.gpuHistory = root.gpuHistory.concat([root.gpu]).slice(-12)
                root.vramUsedMiB = p[2]; root.vramTotalMiB = p[3]
                // time first: setText skips unchanged text, and readers use it to notice a stopped bar
                gpuFile.setText([Math.floor(Date.now() / 1000)].concat(p.slice(0, 4)).join(",") + "\n")
            }
        }
    }
    Timer { interval: 10000; running: root.gpuDown; onTriggered: root.gpuDown = false }
    FileView {
        id: gpuFile
        path: (Quickshell.env("XDG_RUNTIME_DIR") || "/run/user/1000") + "/futist-gpu"
        preload: false
        atomicWrites: true
        printErrors: false
    }

    Process {
        id: netProc
        command: ["nmcli", "-t", "-f", "NAME,TYPE", "connection", "show", "--active"]
        stdout: StdioCollector {
            onStreamFinished: {
                let name = "OFFLINE", type = ""
                for (const l of text.split("\n")) {
                    const [n, t] = l.split(":")
                    if (!n || t === "loopback" || t === "tun" || t === "bridge") continue
                    name = n; type = t.includes("wireless") ? "WIFI" : (t.includes("ethernet") ? "LAN" : t.toUpperCase())
                    break
                }
                root.network = name; root.networkType = type
            }
        }
    }
    Timer { interval: 8000; running: true; repeat: true; triggeredOnStart: true; onTriggered: netProc.running = true }
}
