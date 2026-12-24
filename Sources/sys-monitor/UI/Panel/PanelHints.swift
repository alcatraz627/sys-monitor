import AppKit
import SwiftUI

/// Every phrase the hint line says that is fixed text. One short phrase each,
/// sentence case, no final stop, short enough for the line (`maxLength`);
/// `--self-test` holds them to that.
enum PanelHints {
    /// What fits the line at 10 pt monospaced in the 344 pt of panel content,
    /// read off the render: 54 characters end 20 px short of the right edge.
    static let maxLength = 54

    /// Why the word at the top is what it is.
    static func verdict(_ headline: String) -> String {
        switch headline {
        case "Calm":            return "Nothing is waiting for the CPU or for memory"
        case "Working":         return "Working hard and keeping up"
        case "Busy":            return "Work is starting to queue for the CPU"
        case "Overloaded":      return "Far more work is waiting than the cores can take"
        case "Short on memory": return "macOS is moving memory around to make room"
        case "Memory not read": return "macOS gave no answer about memory"
        case "Slowed by heat":  return "macOS is slowing the Mac to cool it"
        default:                return "Reading the Mac for the first time"
        }
    }
    static let headlines = ["Calm", "Working", "Busy", "Overloaded", "Short on memory", "Slowed by heat", "Memory not read", "Reading"]

    static func core(_ i: Int, kind: String?, load: Double) -> String {
        "Core \(i + 1)" + (kind.map { ", \($0)" } ?? "") + ": \(Int((load * 100).rounded()))%"
    }

    /// What one band of the memory bar is, for someone who has not met the word.
    static func band(_ name: String) -> String {
        switch name {
        case "app":        return "App: what open apps are using themselves"
        case "wired":      return "Wired: held by macOS, cannot be moved"
        case "compressed": return "Compressed: squeezed to make room"
        case "cached":     return "Cached: recent files, given up when room is needed"
        default:           return "Free: not used for anything yet"
        }
    }

    static func leftHeader(open: Bool) -> String {
        open ? "Hide what closed sessions left running" : "Show what closed sessions left running"
    }
    static let keepLeftover = "Never list this job here again"
    static let quitLeftover = "Ask it to quit, with everything it started"
    static let quitLeftoverArmed = "Press again to ask it to quit"

    static func cpuHeader(open: Bool) -> String { open ? "Hide per-core history" : "Show per-core history" }
    static let cpuValue = "Overall CPU load across all cores"
    static let cpuQueueing = "Orange or red: processes are queueing for a core"
    static func cpuGraph(window: Int) -> String { "CPU, last \(window) s, scale 0 to 100%" }
    static let coreStrip = "Load on each core"
    static let heatmap = "Load per core over time, grouped by core type"
    static func dayHeader(open: Bool) -> String { open ? "Hide the day" : "Show the day and who used it" }
    static let groupByApp = "Add up by app"
    static let groupByProject = "Add up by project, whatever tool runs in it"
    static let safeguard = "What the safeguard is watching, and what it stopped"
    static let mine = "Mine: agents' heavy jobs give way to you"
    static let mineOff = "Turn it off: agents' jobs run at full speed"
    static let mineOn = "Turn it on: agents' heavy jobs slow down"
    static let mineUntil = "When it ends"
    static let mineTyped = "Type a time, such as 23:30 or 9 pm"
    static let mineNoEnd = "On for as long as you leave it on"
    static let mineStrip = "Drag to set the end, orange is agents with a turn"
    static let mineJobs = "What agents run now; Mine makes the heavy ones wait"
    static let mineSlow = "Runs only when nothing else needs the Mac"
    static let sensors = "Heat, fans and power, part by part"
    static let sensorDrag = "Drag to turn, scroll or pinch to zoom, press a part"
    static let sensorDragOnly = "Drag to turn, pinch or \u{2325} scroll to zoom"
    static let sensorMoment = "Hold this time or return to live (Esc)"
    static let sensorIn = "Closer (+)"
    static let sensorOut = "Farther (\u{2212})"
    static let sensorHome = "The whole Mac again (0)"
    static let sensorBack = "Let go of it (Esc)"
    static let sensorFine = "Every 2 seconds while this page is open"
    static let sensorDay = "Once a minute, also while the panel is closed"
    static let sensorLanes = "Each lane is a part, by its own cool and hot"
    static let sensorCores = "How many cores' worth of work is being done"
    static let sensorPower = "Where the watts go, and what the charger gives"
    static let sensorBands = "Share of all sensors that are cool, warm and hot"
    static let sensorCost = "What reading the sensors in the background costs"
    static let sensorCharts = "Show all graphs"
    static let sensorMachine = "Show the Mac"
    static let sensorWatts = "What the whole Mac draws"
    static let pause = "Pause it: no CPU, but it keeps its memory"
    static let pauseArmed = "Press again to pause it and what it started"
    static let resume = "Resume it"
    static let resumeAll = "Resume everything that is paused"
    static let tellMe = "Tell me when it passes a memory limit"
    static let tellMeOff = "Stop telling me about it"
    static let portColumn = "The port it listens on"
    static let listProcesses = "List every process"
    static let pin = "Pin the panel open"
    static let unpin = "Unpin (outside clicks close the panel again)"

    static func memHeader(open: Bool) -> String { open ? "Hide memory breakdown" : "Show memory breakdown" }
    static let memValue = "Memory in use, as Activity Monitor counts it"
    static let memReclaiming = "Orange or red: the Mac is reclaiming memory"
    static func memGraph(window: Int) -> String { "Memory, last \(window) s, scaled to the range shown" }
    static let memPools = "Memory split: app, wired, compressed, cached, free"
    static let swap = "Swap in use; steady growth means RAM is short"
    static let reclaim = "Memory the Mac is reclaiming from compression and swap"
    static let pressure = "Memory pressure: normal, warn or critical"
    static let measuring = "Still measuring, needs two samples"

    static func throughputHeader(open: Bool) -> String {
        open ? "Hide the processes behind this rate" : "Show the processes behind this rate"
    }
    static let netFigures = "Network traffic: received \u{2193} and sent \u{2191} per second"
    static let diskFigures = "Disk traffic: read \u{2193} and written \u{2191} per second"
    static func activityGraph(window: Int) -> String { "Activity, last \(window) s, log scale" }
    static let consumers = "Processes behind this rate, busiest first"
    static let interfaces = "Each connection; VPN traffic is inside the others"

    static let power = "Power draw of CPU, GPU and Neural Engine"
    static let measureAgain = "Measure the folders again"
    static let measure = "Measure the folders in your home"
    static let powerWaiting = "Power reading not ready"
    static let powerApps = "What the processes drew; this Mac gives no CPU total"

    static let sortPicker = "Sort the list by this metric"
    static let filterField = "A name, a port like :3000, or a limit like >5:cpu"
    static let clearFilter = "Clear the filter"
    static let openFind = "Find by name, port or limit (\u{2318}F)"
    static let closeFind = "Close find"
    static let coverage = "Top rows of the current sort"
    static let cpuColumn = "CPU use as a share of one core"
    static let diskColumn = "Disk read and write per second"
    static let netColumn = "Network traffic per second"
    static let powerColumn = "Power draw in watts"
    static let memColumn = "Memory in use"
    static let pidColumn = "Process ID"
    static let restrictedColumn = "macOS hides this process's disk, network and power"
    static let netPending = "Network use is still being measured"
    static func groupBadge(_ n: Int) -> String { "\(n) processes added up in this row" }

    static let pinRow = "Pin this process to the top"
    static let unpinRow = "Unpin this process"
    static let bringToFront = "Bring this app to the front"
    static let terminate = "Ask to quit (SIGTERM)"
    static let terminateArmed = "Press again to send SIGTERM"
    static let forceQuit = "Force quit now (SIGKILL)"
    static let forceQuitArmed = "Press again to send SIGKILL"
    static let copyPath = "Copy the path"
    static let reveal = "Reveal in Finder"

    static let selfCost = "sys-monitor's own CPU and memory use"
    static let openSettings = "Open Settings"
    static let openMac = "Open this Mac in 3D"
    static let copySnapshot = "Copy a diagnosis: what is wrong, and what is behind it"
    static let openActivityMonitor = "Open Activity Monitor"
    static let quit = "Quit sys-monitor"
    static let grip = "Drag for height, double-click to fit"
    static func load(cores: Int) -> String { "Load over 1, 5 and 15 minutes (\(cores) cores), and uptime" }
    static func storage(used: String, total: String) -> String {
        // One unit is said once; two different ones are both said.
        "\(total.hasSuffix(" GB") ? used.replacingOccurrences(of: " GB", with: "") : used) of \(total) used on the startup disk"
    }

    /// Every fixed phrase, for the self-test that holds them to the shape.
    static func all() -> [String] {
        [dayHeader(open: true), dayHeader(open: false), groupByApp, listProcesses, groupByProject, safeguard, mine, mineOff, mineOn, mineUntil, mineTyped, mineNoEnd, mineStrip, mineJobs, mineSlow, sensors, sensorDrag, sensorDragOnly, sensorMoment, sensorIn, sensorOut, sensorHome, sensorBack, sensorFine, sensorDay, sensorLanes, sensorCores, sensorPower, sensorBands, sensorCost, sensorCharts, sensorMachine, sensorWatts,
         pause, pauseArmed, resume, resumeAll, tellMe, tellMeOff, portColumn,
         cpuHeader(open: true), cpuHeader(open: false), cpuValue, cpuQueueing,
         cpuGraph(window: 300), coreStrip, heatmap, pin, unpin,
         memHeader(open: true), memHeader(open: false), memValue, memReclaiming,
         memGraph(window: 300), memPools, swap, reclaim, pressure, measuring,
         throughputHeader(open: true), throughputHeader(open: false),
         netFigures, diskFigures, activityGraph(window: 300), consumers, interfaces,
         power, powerWaiting, sortPicker, filterField, clearFilter, openFind, closeFind, coverage,
         cpuColumn, diskColumn, netColumn, powerColumn, memColumn, pidColumn,
         restrictedColumn, netPending, groupBadge(99), pinRow, unpinRow, bringToFront,
         terminate, terminateArmed, forceQuit, forceQuitArmed, copyPath, reveal,
         selfCost, openSettings, openMac, copySnapshot, openActivityMonitor, quit, grip,
         load(cores: 24), storage(used: "994.00 GB", total: "994.00 GB"),
         leftHeader(open: true), leftHeader(open: false), keepLeftover, quitLeftover, quitLeftoverArmed,
         core(23, kind: "Performance", load: 1)]
            + headlines.map(verdict) + ["app", "wired", "compressed", "cached", "free"].map(band)
    }
}
