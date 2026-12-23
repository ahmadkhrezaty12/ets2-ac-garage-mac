// Garage — a small game launcher for this Mac.
// Each game has modes (performance / quality); launching a mode picks the
// resolution for the connected screen, writes the game's settings, makes sure
// the PXN force-feedback daemon is running, and starts the game.
//
// Games and modes live in ~/Library/Application Support/Garage/games.json.

import AppKit
import CoreImage
import SwiftUI

// MARK: - Model

struct Resolution: Codable, Hashable {
	var width: Int
	var height: Int
}

struct ScreenProfile: Codable, Hashable {
	var resolution: Resolution
	var scale: Double
}

struct Mode: Codable, Identifiable, Hashable {
	var id: String
	var name: String
	var subtitle: String
	var symbol: String
	/// Settings written for every screen.
	var settings: [String: String]
	/// Resolution and render scale for the MacBook screen alone.
	var builtin: ScreenProfile
	/// Resolution and render scale when an external screen is connected.
	var external: ScreenProfile
}

struct Runner: Codable, Hashable {
	/// "crossover" or "sikarugir".
	var kind: String
	/// CrossOver bottle name.
	var bottle: String
	/// Sikarugir wrapper app path; nil when the game has none.
	var wrapper: String?
}

struct Game: Codable, Identifiable, Hashable {
	var id: String
	var name: String
	var emoji: String
	var runner: Runner
	var steamAppId: String
	var processMatch: String
	/// SCS-style config file (uset key "value"); empty if the game has none.
	var configPath: String
	/// "scs" (default) or "ini". INI settings are keyed "SECTION.KEY".
	var configFormat: String? = nil
	/// File copied to configPath when the game hasn't created it yet.
	var configSeed: String? = nil
	var usesWheel: Bool
	var modes: [Mode]
}

struct Library: Codable {
	var games: [Game]
}

// MARK: - Paths and shell

enum Paths {
	static let home = FileManager.default.homeDirectoryForCurrentUser.path
	static let support = home + "/Library/Application Support/Garage"
	static let logs = home + "/Library/Logs/Garage"
	static let games = support + "/games.json"
	static let crossoverWine = "/Applications/CrossOver.app/Contents/SharedSupport/CrossOver/bin/wine"
	static let bottles = home + "/Library/Application Support/CrossOver/Bottles"
	static let ets2Wrapper = "~/Applications/Sikarugir/ETS2.app"
	static let daemon = support + "/bin/t150d"
	static let daemonLog = logs + "/daemon.log"
	// Phone dashboard: a telemetry plugin inside the game + a small web server.
	static let dashDir = support + "/dash"
	static let dashServer = dashDir + "/server.py"
	static let dashLog = logs + "/dash.log"
	static let dashPlugin = dashDir + "/plugin/build/dash_telemetry.dll"
	static let python = "/opt/homebrew/bin/python3"
	static let dashPort = 8800
	static let mirrorApp = home + "/Applications/MirrorCam.app"
	static let adb = home + "/Library/Android/sdk/platform-tools/adb"
	/// ETS2's plugin folder. Sikarugir's Steam links to the same steamapps, so
	/// this one folder serves both environments.
	static let ets2Plugins = bottles + "/ETS2/drive_c/Program Files (x86)/Steam/steamapps/common/Euro Truck Simulator 2/bin/win_x64/plugins"

	/// Assetto Corsa's install folder (same shared steamapps).
	static let acDir = bottles + "/ETS2/drive_c/Program Files (x86)/Steam/steamapps/common/assettocorsa"

	static func expand(_ p: String) -> String {
		p.hasPrefix("~/") ? home + String(p.dropFirst(1)) : p
	}
}

@discardableResult
func sh(_ cmd: String) -> (status: Int32, out: String) {
	let p = Process()
	p.executableURL = URL(fileURLWithPath: "/bin/zsh")
	p.arguments = ["-c", cmd]
	let pipe = Pipe()
	p.standardOutput = pipe
	p.standardError = pipe
	do { try p.run() } catch { return (-1, "\(error)") }
	let data = pipe.fileHandleForReading.readDataToEndOfFile()
	p.waitUntilExit()
	return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}

func quote(_ s: String) -> String {
	"'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

// MARK: - External screen mode

/// Switches the external screen to the game's resolution while playing, and
/// back afterwards. Wine reads the screen when it starts, so this has to run
/// before Steam is opened.
enum ScreenMode {
	static let savedKey = "savedScreenModeID"

	static func external() -> CGDirectDisplayID? {
		var n: UInt32 = 0
		var ids = [CGDirectDisplayID](repeating: 0, count: 8)
		CGGetOnlineDisplayList(8, &ids, &n)
		return ids.prefix(Int(n)).first { CGDisplayIsBuiltin($0) == 0 }
	}

	static func modes(_ id: CGDirectDisplayID) -> [CGDisplayMode] {
		let opt = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
		return (CGDisplayCopyAllDisplayModes(id, opt) as? [CGDisplayMode]) ?? []
	}

	static func apply(_ id: CGDirectDisplayID, _ m: CGDisplayMode) -> Bool {
		var cfg: CGDisplayConfigRef?
		guard CGBeginDisplayConfiguration(&cfg) == .success else { return false }
		CGConfigureDisplayWithDisplayMode(cfg, id, m, nil)
		return CGCompleteDisplayConfiguration(cfg, .forSession) == .success
	}

	/// Sets the external screen to exactly w×h pixels (no Retina scaling, so
	/// macOS has nothing to upscale). Remembers the old mode once.
	/// Returns nil if nothing needed changing, true/false for the switch.
	static func switchTo(width w: Int, height h: Int) -> Bool? {
		guard let id = external(), let cur = CGDisplayCopyDisplayMode(id) else { return nil }
		if cur.width == w && cur.height == h && cur.pixelWidth == w { return nil }
		let rate = cur.refreshRate
		let cands = modes(id).filter { $0.width == w && $0.height == h && $0.pixelWidth == w && $0.isUsableForDesktopGUI() }
		guard let m = cands.first(where: { $0.refreshRate == rate }) ?? cands.max(by: { $0.refreshRate < $1.refreshRate }) else { return false }
		if UserDefaults.standard.object(forKey: savedKey) == nil {
			UserDefaults.standard.set(Int(cur.ioDisplayModeID), forKey: savedKey)
		}
		let ok = apply(id, m)
		Thread.sleep(forTimeInterval: 2)
		return ok
	}

	static var hasSaved: Bool { UserDefaults.standard.object(forKey: savedKey) != nil }

	/// Puts back the mode the screen had before the first switch.
	@discardableResult
	static func restore() -> Bool {
		guard hasSaved else { return false }
		let saved = Int32(UserDefaults.standard.integer(forKey: savedKey))
		UserDefaults.standard.removeObject(forKey: savedKey)
		guard let id = external(), let m = modes(id).first(where: { $0.ioDisplayModeID == saved }) else { return false }
		return apply(id, m)
	}
}

// MARK: - Default library

func defaultLibrary() -> Library {
	let common: [String: String] = [
		"r_vsync": "1",
		"r_fullscreen": "1",
		"r_anisotropy_factor": "16",
		"r_dof": "0",
	]
	let perf = Mode(
		id: "performance", name: "أداء", subtitle: "60 فريم ثابتة",
		symbol: "bolt.fill",
		settings: common.merging([
			"t_limit_fps": "300",
			"r_ssao": "1",
			"r_mirror_group": "2",
			"r_mirror_view_distance": "120",
		]) { $1 },
		builtin: ScreenProfile(resolution: Resolution(width: 1470, height: 918), scale: 1.0),
		external: ScreenProfile(resolution: Resolution(width: 1920, height: 1080), scale: 1.0))
	let quality = Mode(
		id: "quality", name: "جودة", subtitle: "30 فريم · صورة أنعم",
		symbol: "sparkles",
		settings: common.merging([
			"t_limit_fps": "30",
			"r_ssao": "2",
			"r_mirror_group": "3",
			"r_mirror_view_distance": "160",
		]) { $1 },
		builtin: ScreenProfile(resolution: Resolution(width: 1470, height: 918), scale: 1.5),
		external: ScreenProfile(resolution: Resolution(width: 1920, height: 1080), scale: 1.33))
	let ets2 = Game(
		id: "ets2", name: "Euro Truck Simulator 2", emoji: "🚛",
		runner: Runner(kind: "crossover", bottle: "ETS2", wrapper: Paths.ets2Wrapper),
		steamAppId: "227300", processMatch: "eurotrucks2",
		configPath: "~/Documents/Euro Truck Simulator 2/config.cfg",
		usesWheel: true, modes: [perf, quality])
	return Library(games: [ets2, assettoCorsa()])
}

/// Assetto Corsa (vanilla, through Content Manager in Sikarugir). Both modes
/// cap the frame rate at 60: uncapped it renders hundreds of frames in menus
/// and heats the fanless MacBook Air for nothing.
func assettoCorsa() -> Game {
	let common: [String: String] = [
		"VIDEO.FULLSCREEN": "1",
		"VIDEO.VSYNC": "0",
		"VIDEO.FPS_CAP_MS": "16.6666666666667",
		"VIDEO.REFRESH": "60",
		"EFFECTS.MOTION_BLUR": "0",
		"POST_PROCESS.DOF": "0",
		"POST_PROCESS.HEAT_SHIMMER": "0",
		"POST_PROCESS.FILTER": "__Sol",
	]
	let smooth = Mode(
		id: "smooth", name: "سلسة", subtitle: "60 فريم · أخف عالجهاز وأبرد",
		symbol: "bolt.fill",
		settings: common.merging([
			"VIDEO.AASAMPLES": "2",
			"VIDEO.ANISOTROPIC": "4",
			"VIDEO.SHADOW_MAP_SIZE": "2048",
			"EFFECTS.SMOKE": "1",
			"EFFECTS.FXAA": "0",
			"CUBEMAP.SIZE": "256",
			"CUBEMAP.FACES_PER_FRAME": "1",
			"MIRROR.SIZE": "256",
			"MIRROR.HQ": "0",
			"ASSETTOCORSA.WORLD_DETAIL": "3",
			// Sol's lighting needs post-processing; keep it, but cheap.
			"POST_PROCESS.ENABLED": "1",
			"POST_PROCESS.QUALITY": "1",
			"POST_PROCESS.GLARE": "0",
			"POST_PROCESS.RAYS_OF_GOD": "0",
			"POST_PROCESS.FXAA": "0",
		]) { $1 },
		builtin: ScreenProfile(resolution: Resolution(width: 1470, height: 918), scale: 1.0),
		external: ScreenProfile(resolution: Resolution(width: 1920, height: 1080), scale: 1.0))
	let strong = Mode(
		id: "quality", name: "قوية", subtitle: "60 فريم · صورة أحلى وأسخن",
		symbol: "sparkles",
		settings: common.merging([
			"VIDEO.AASAMPLES": "4",
			"VIDEO.ANISOTROPIC": "16",
			"VIDEO.SHADOW_MAP_SIZE": "2048",
			"EFFECTS.SMOKE": "3",
			"EFFECTS.FXAA": "0",
			"CUBEMAP.SIZE": "1024",
			"CUBEMAP.FACES_PER_FRAME": "1",
			"MIRROR.SIZE": "512",
			"MIRROR.HQ": "1",
			"ASSETTOCORSA.WORLD_DETAIL": "5",
			"POST_PROCESS.ENABLED": "1",
			"POST_PROCESS.QUALITY": "3",
			"POST_PROCESS.GLARE": "2",
			"POST_PROCESS.RAYS_OF_GOD": "1",
			"POST_PROCESS.FXAA": "1",
		]) { $1 },
		builtin: ScreenProfile(resolution: Resolution(width: 1470, height: 918), scale: 1.0),
		external: ScreenProfile(resolution: Resolution(width: 1920, height: 1080), scale: 1.0))
	return Game(
		id: "ac", name: "Assetto Corsa", emoji: "🏎️",
		runner: Runner(kind: "sikarugir", bottle: "ETS2", wrapper: Paths.ets2Wrapper),
		steamAppId: "244210", processMatch: #"acs\.exe|AssettoCorsa\.exe"#,
		configPath: "~/Documents/Assetto Corsa/cfg/video.ini",
		configFormat: "ini",
		configSeed: Paths.acDir + "/cfg/video.ini",
		usesWheel: true, modes: [smooth, strong])
}

// MARK: - Engine

@MainActor
final class Garage: ObservableObject {
	@Published var library = Library(games: [])
	@Published var wheelConnected = false
	@Published var ffbRunning = false
	@Published var externalScreen = false
	@Published var screenName = ""
	@Published var hudOn = false
	@Published var runningGame: String?
	@Published var message = ""
	@Published var busy = false
	@Published var strength: Double = {
		let v = UserDefaults.standard.object(forKey: "ffbStrength") as? Double
		return v ?? 100
	}()
	@Published var pending: (Game, Mode)?
	/// Phone dashboard on/off, its address for the phone, and whether game data is flowing.
	@Published var dashOn: Bool = UserDefaults.standard.object(forKey: "phoneDash") as? Bool ?? true
	@Published var dashURL = ""
	@Published var dashLive = false
	/// Name of a connected VPN on the Mac; most VPNs cut the phone off from the Mac.
	@Published var vpnName: String?
	/// Android phone linked over wireless debugging (adb), shown by its model name.
	@Published var adbPhone: String?
	/// Set once the launched game has been seen running, so its exit can be noticed.
	private var sawGameRunning = false
	private var gameGoneTicks = 0

	private var timer: Timer?

	init() {
		NSWorkspace.shared.notificationCenter.addObserver(
			forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
		) { [weak self] note in
			let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
			let name = app?.localizedName ?? "?"
			let bundle = app?.bundleIdentifier ?? "?"
			Task { @MainActor in self?.focusChanged(name: name, bundle: bundle) }
		}
		load()
		if dashOn { ensureDash() }
		refresh()
		timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
			Task { @MainActor in self?.refresh() }
		}
	}

	func load() {
		let fm = FileManager.default
		try? fm.createDirectory(atPath: Paths.support, withIntermediateDirectories: true)
		try? fm.createDirectory(atPath: Paths.logs, withIntermediateDirectories: true)
		if let data = fm.contents(atPath: Paths.games),
		   let lib = try? JSONDecoder().decode(Library.self, from: data) {
			library = lib
			// Older files have no wrapper for ETS2.
			for i in library.games.indices where library.games[i].id == "ets2" && library.games[i].runner.wrapper == nil {
				library.games[i].runner.wrapper = Paths.ets2Wrapper
				save()
			}
			if !library.games.contains(where: { $0.id == "ac" }) {
				library.games.append(assettoCorsa())
				save()
			}
		} else {
			library = defaultLibrary()
			save()
		}
	}

	func save() {
		let enc = JSONEncoder()
		enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
		if let data = try? enc.encode(library) {
			FileManager.default.createFile(atPath: Paths.games, contents: data)
		}
	}

	func refresh() {
		let screens = NSScreen.screens
		externalScreen = screens.count > 1
		screenName = NSScreen.main?.localizedName ?? ""
		wheelConnected = sh("ioreg -r -c IOUSBHostDevice -l -w0 | grep -q '\"USB Product Name\" = \"PXN V10 Pro\"'").status == 0
		ffbRunning = sh("pgrep -x t150d").status == 0
		runningGame = library.games.first { sh("pgrep -f \(quote($0.processMatch))").status == 0 }?.id
		if let id = runningGame, let g = library.games.first(where: { $0.id == id }) {
			// Wheel input doesn't count as activity for macOS, so keep the
			// screens awake for as long as the game runs.
			if sh("pgrep -f 'caffeinate -dis -w'").status != 0,
			   let pid = sh("pgrep -f \(quote(g.processMatch))").out.split(separator: "\n").first {
				sh("nohup caffeinate -dis -w \(pid) >/dev/null 2>&1 &")
			}
			sawGameRunning = true
			gameGoneTicks = 0
		} else if sawGameRunning && ScreenMode.hasSaved {
			gameGoneTicks += 1
			if gameGoneTicks >= 2 {  // gone for ~6 s, not just a restart blip
				sawGameRunning = false
				gameGoneTicks = 0
				if ScreenMode.restore() { message = "🖥️ رجّعت الشاشة لإعداداتها" }
			}
		}
		if let g = library.games.first {
			hudOn = hudEnabled(g.runner)
		}
		refreshDash()
	}

	// MARK: Phone dashboard

	func dashServerRunning() -> Bool { sh("pgrep -f \(quote(Paths.dashServer))").status == 0 }

	/// Starts the dashboard web server (if needed) and puts the telemetry
	/// plugin into the game's plugin folder.
	func ensureDash() {
		if !dashServerRunning() {
			trimLog(Paths.dashLog, maxBytes: 2_000_000)
			sh("nohup \(Paths.python) -I \(quote(Paths.dashServer)) --port \(Paths.dashPort) >> \(quote(Paths.dashLog)) 2>&1 &")
		}
		installDashPlugin()
		// Mirror video for the phone (needs the screen-recording permission once).
		if sh("pgrep -x MirrorCam").status != 0, FileManager.default.fileExists(atPath: Paths.mirrorApp) {
			sh("open -g -j \(quote(Paths.mirrorApp))")
		}
	}

	func installDashPlugin() {
		let fm = FileManager.default
		guard fm.fileExists(atPath: Paths.dashPlugin) else { return }
		let dest = Paths.ets2Plugins + "/dash_telemetry.dll"
		try? fm.createDirectory(atPath: Paths.ets2Plugins, withIntermediateDirectories: true)
		if !fm.contentsEqual(atPath: Paths.dashPlugin, andPath: dest) {
			try? fm.removeItem(atPath: dest)
			try? fm.copyItem(atPath: Paths.dashPlugin, toPath: dest)
		}
	}

	func setDash(_ on: Bool) {
		dashOn = on
		UserDefaults.standard.set(on, forKey: "phoneDash")
		if on {
			ensureDash()
			message = "📱 شاشة الموبايل شغّالة. امسح الـQR من الموبايل."
		} else {
			sh("pkill -f \(quote(Paths.dashServer))")
			sh("pkill -x MirrorCam")
			// Without the plugin the game skips its "advanced SDK" notice.
			try? FileManager.default.removeItem(atPath: Paths.ets2Plugins + "/dash_telemetry.dll")
			message = "📱 وقّفت شاشة الموبايل" + (runningGame != nil ? " (البلاجن بيطلع من اللعبة بالتشغيلة الجاية)" : "")
		}
		refreshDash()
	}

	func refreshDash() {
		guard dashOn else { dashURL = ""; dashLive = false; vpnName = nil; return }
		let vpn = sh("scutil --nc list | grep '(Connected)'").out
		if let r = vpn.range(of: #"\"[^\"]+\""#, options: .regularExpression) {
			vpnName = String(vpn[r]).replacingOccurrences(of: "\"", with: "")
		} else {
			vpnName = vpn.isEmpty ? nil : "VPN"
		}
		let r = sh("curl -s -m 0.6 http://127.0.0.1:\(Paths.dashPort)/info")
		if r.status == 0, let data = r.out.data(using: .utf8),
		   let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
			dashURL = info["url"] as? String ?? ""
			let age = info["age"] as? Double ?? -1
			dashLive = age >= 0 && age < 3
		} else {
			dashURL = ""
			dashLive = false
		}
		// linkAndroidPhone()  // off: the user wants the plain Wi-Fi way
	}

	/// The home network/VPN blocks the phone from reaching the Mac, so the Mac
	/// reaches the phone instead: over wireless debugging (paired once), adb
	/// maps the phone's localhost:8800 to the dashboard here.
	func linkAndroidPhone() {
		guard FileManager.default.isExecutableFile(atPath: Paths.adb) else { adbPhone = nil; return }
		let adb = quote(Paths.adb)
		var devices = sh("\(adb) devices -l").out.split(separator: "\n").filter { $0.contains(" device ") }
		if devices.isEmpty {
			// Paired phones announce themselves on the network; connect to them.
			for line in sh("\(adb) mdns services").out.split(separator: "\n") where line.contains("_adb-tls-connect") {
				if let addr = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).last {
					sh("\(adb) connect \(addr)")
				}
			}
			devices = sh("\(adb) devices -l").out.split(separator: "\n").filter { $0.contains(" device ") }
		}
		guard let dev = devices.first, let serial = dev.split(separator: " ").first else { adbPhone = nil; return }
		let s = quote(String(serial))
		if !sh("\(adb) -s \(s) reverse --list").out.contains("tcp:\(Paths.dashPort)") {
			sh("\(adb) -s \(s) reverse tcp:\(Paths.dashPort) tcp:\(Paths.dashPort)")
		}
		let model = dev.split(separator: " ").first { $0.hasPrefix("model:") }.map { String($0.dropFirst(6)).replacingOccurrences(of: "_", with: " ") }
		adbPhone = model ?? "Android"
	}

	// MARK: Focus watch

	static let focusLog = Paths.logs + "/focus.log"

	/// While a game runs, notes every app that comes to the front, to find
	/// what pulls the focus away from the game.
	func focusChanged(name: String, bundle: String) {
		guard runningGame != nil else { return }
		let f = DateFormatter()
		f.dateFormat = "yyyy-MM-dd HH:mm:ss"
		let line = "\(f.string(from: Date()))  \(name)  (\(bundle))\n"
		if let h = FileHandle(forWritingAtPath: Garage.focusLog) {
			h.seekToEndOfFile()
			h.write(Data(line.utf8))
			try? h.close()
		} else {
			FileManager.default.createFile(atPath: Garage.focusLog, contents: Data(line.utf8))
		}
		let isGame = bundle.lowercased().contains("sikarugir") || bundle.lowercased().contains("crossover") || bundle.lowercased().contains("wine") || name.lowercased().contains("wine") || name.contains("ETS2")
		if !isGame {
			message = "⚠️ «\(name)» خطف التركيز من اللعبة"
		}
	}

	// MARK: Settings file

	/// Rewrites `uset key "value"` lines, appending keys the file lacks.
	func applyConfig(path: String, values: [String: String]) throws {
		let url = URL(fileURLWithPath: Paths.expand(path))
		var text = try String(contentsOf: url, encoding: .utf8)
		try? FileManager.default.removeItem(atPath: url.path + ".bak-garage")
		try FileManager.default.copyItem(atPath: url.path, toPath: url.path + ".bak-garage")
		var lines = text.components(separatedBy: "\n")
		var pending = values
		for i in lines.indices {
			let parts = lines[i].split(separator: " ", maxSplits: 2)
			guard parts.count >= 2, parts[0] == "uset" else { continue }
			let key = String(parts[1])
			if let v = pending[key] {
				lines[i] = "uset \(key) \"\(v)\""
				pending.removeValue(forKey: key)
			}
		}
		if !pending.isEmpty {
			let insertAt = lines.lastIndex { $0.hasPrefix("uset ") }.map { $0 + 1 } ?? lines.count
			lines.insert(contentsOf: pending.sorted { $0.key < $1.key }.map { "uset \($0.key) \"\($0.value)\"" }, at: insertAt)
		}
		text = lines.joined(separator: "\n")
		try text.write(to: url, atomically: true, encoding: .utf8)
	}

	/// Writes SECTION.KEY values into an INI file, adding missing keys and
	/// sections. Creates the file from `seed` the first time.
	func applyIni(path: String, seed: String?, values: [String: String]) throws {
		let target = Paths.expand(path)
		let fm = FileManager.default
		if !fm.fileExists(atPath: target) {
			try fm.createDirectory(atPath: (target as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
			if let seed, fm.fileExists(atPath: seed) {
				try fm.copyItem(atPath: seed, toPath: target)
			} else {
				fm.createFile(atPath: target, contents: Data())
			}
		}
		let url = URL(fileURLWithPath: target)
		try? fm.removeItem(atPath: target + ".bak-garage")
		try fm.copyItem(atPath: target, toPath: target + ".bak-garage")
		var lines = try String(contentsOf: url, encoding: .utf8)
			.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
		var pending: [String: [String: String]] = [:]
		for (k, v) in values {
			let parts = k.split(separator: ".", maxSplits: 1).map(String.init)
			guard parts.count == 2 else { continue }
			pending[parts[0], default: [:]][parts[1]] = v
		}
		var section = ""
		var sectionEnd: [String: Int] = [:]
		for i in lines.indices {
			let t = lines[i].trimmingCharacters(in: .whitespaces)
			if t.hasPrefix("[") && t.hasSuffix("]") {
				section = String(t.dropFirst().dropLast())
				sectionEnd[section] = i + 1
				continue
			}
			guard !section.isEmpty, let eq = t.firstIndex(of: "=") else { continue }
			if !t.isEmpty { sectionEnd[section] = i + 1 }
			let key = t[..<eq].trimmingCharacters(in: .whitespaces)
			if let v = pending[section]?[key] {
				lines[i] = "\(key)=\(v)"
				pending[section]?.removeValue(forKey: key)
			}
		}
		// Missing keys: append inside their section (last section first so
		// earlier insert positions stay valid), or add the section at the end.
		for (sec, end) in sectionEnd.sorted(by: { $0.value > $1.value }) {
			guard let rest = pending[sec], !rest.isEmpty else { continue }
			lines.insert(contentsOf: rest.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }, at: end)
			pending[sec] = nil
		}
		for (sec, rest) in pending.sorted(by: { $0.key < $1.key }) where !rest.isEmpty {
			lines.append("")
			lines.append("[\(sec)]")
			lines.append(contentsOf: rest.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" })
		}
		try lines.joined(separator: "\r\n").write(to: url, atomically: true, encoding: .utf8)
	}

	// MARK: Bottle settings

	func bottleConf(_ bottle: String) -> String {
		Paths.bottles + "/\(bottle)/cxbottle.conf"
	}

	func wrapperPlist(_ r: Runner) -> String? {
		r.wrapper.map { Paths.expand($0) + "/Contents/Info.plist" }
	}

	func hasWrapper(_ r: Runner) -> Bool {
		guard let p = wrapperPlist(r) else { return false }
		return FileManager.default.fileExists(atPath: p)
	}

	func hudEnabled(_ r: Runner) -> Bool {
		if r.kind == "sikarugir" {
			guard let p = wrapperPlist(r), let d = NSDictionary(contentsOfFile: p) else { return false }
			return (d["METAL_HUD"] as? Int ?? 0) == 1
		}
		guard let t = try? String(contentsOfFile: bottleConf(r.bottle), encoding: .utf8) else { return false }
		return t.contains("\"MTL_HUD_ENABLED\" = \"1\"")
	}

	/// Sets one key in the wrapper's Info.plist, which Sikarugir reads at launch.
	func setWrapperKey(_ r: Runner, _ key: String, _ value: Any) {
		guard let p = wrapperPlist(r), let d = NSMutableDictionary(contentsOfFile: p) else { return }
		d[key] = value
		d.write(toFile: p, atomically: true)
	}

	func setHUD(_ on: Bool) {
		guard let g = library.games.first else { return }
		if g.runner.kind == "sikarugir" {
			setWrapperKey(g.runner, "METAL_HUD", on ? 1 : 0)
		} else {
			let path = bottleConf(g.runner.bottle)
			guard var t = try? String(contentsOfFile: path, encoding: .utf8) else { return }
			let line = "\"MTL_HUD_ENABLED\" = \"\(on ? 1 : 0)\""
			if let r = t.range(of: #""MTL_HUD_ENABLED" = "[01]""#, options: .regularExpression) {
				t.replaceSubrange(r, with: line)
			} else if let r = t.range(of: "[EnvironmentVariables]\n") {
				t.insert(contentsOf: line + "\n", at: r.upperBound)
			}
			try? t.write(toFile: path, atomically: true, encoding: .utf8)
		}
		hudOn = on
		message = on ? "عدّاد الفريمات رح يظهر من التشغيلة الجاية" : "عدّاد الفريمات رح ينخفى من التشغيلة الجاية"
	}

	/// Switches a game between CrossOver and Sikarugir.
	func setRunner(_ gameId: String, _ kind: String) {
		guard let i = library.games.firstIndex(where: { $0.id == gameId }) else { return }
		library.games[i].runner.kind = kind
		save()
		refresh()
		message = kind == "sikarugir" ? "رح تشتغل اللعبة من Sikarugir (مجاني)" : "رح تشتغل اللعبة من CrossOver"
	}

	/// The wineserver of the other environment, if one is up: both share the
	/// same Steam library, so running both at once is asking for trouble.
	func otherEnvironmentRunning(_ r: Runner) -> String? {
		let out = sh("pgrep -fl wineserver").out
		let cx = out.contains("CrossOver.app")
		let sk = out.contains("/Sikarugir/")
		if r.kind == "sikarugir" && cx { return "CrossOver" }
		if r.kind != "sikarugir" && sk { return "Sikarugir" }
		return nil
	}

	// MARK: FFB

	func trimLog(_ path: String, maxBytes: Int = 20_000_000) {
		if let a = try? FileManager.default.attributesOfItem(atPath: path),
		   let size = a[.size] as? Int, size > maxBytes {
			FileManager.default.createFile(atPath: path, contents: nil)
		}
	}

	func startFFB() {
		trimLog(Paths.daemonLog)
		let cap = Int(strength.rounded())
		sh("PXN_FFB_MAX=\(cap) nohup \(quote(Paths.daemon)) -v -w >> \(quote(Paths.daemonLog)) 2>&1 &")
		Thread.sleep(forTimeInterval: 1.5)
	}

	func ensureFFB() -> Bool {
		if sh("pgrep -x t150d").status == 0 { return true }
		guard FileManager.default.isExecutableFile(atPath: Paths.daemon) else { return false }
		startFFB()
		return sh("pgrep -x t150d").status == 0
	}

	/// Applies a new strength cap. The daemon reads it when it starts, so it
	/// is restarted; a running game's proxy reconnects to the new one itself.
	func applyStrength() {
		UserDefaults.standard.set(strength, forKey: "ffbStrength")
		let running = sh("pgrep -x t150d").status == 0
		if running {
			sh("pkill -INT -x t150d")
			Thread.sleep(forTimeInterval: 1.2)
			startFFB()
		}
		refresh()
		message = "قوة المقود: \(Int(strength.rounded()))%" + (running ? " (تطبّقت هلق)" : " (بتتطبّق مع التشغيلة الجاية)")
	}

	// MARK: Screen change guard

	/// What the screens look like now, to compare with what CrossOver saw.
	func screenSignature() -> String {
		NSScreen.screens.map { "\($0.localizedName):\(Int($0.frame.width))x\(Int($0.frame.height))" }
			.joined(separator: "|")
	}

	func wineRunning() -> Bool { sh("pgrep -x wineserver").status == 0 }

	/// Closes the environment's Steam (and everything else in it) when no game
	/// is running, so Wine starts fresh and sees the screen as it is now.
	func closeIdleWine(_ r: Runner) {
		let pattern = r.kind == "sikarugir" ? "/Sikarugir/.*/bin/wineserver" : "CrossOver.app/.*/wineserver"
		guard sh("pgrep -f \(quote(pattern))").status == 0 else { return }
		sh("pkill -TERM -f \(quote(pattern))")
		for _ in 0..<20 {
			Thread.sleep(forTimeInterval: 0.5)
			if sh("pgrep -f \(quote(pattern))").status != 0 { break }
		}
		Thread.sleep(forTimeInterval: 1)
	}

	/// Windows programs (steam.exe, winedevice.exe…) left behind after their
	/// wineserver died. They can't do anything but keep spinning the CPU, and
	/// each game launch used to add another Steam. Only called with no game open.
	func closeOrphanWine() {
		let pattern = #"'^C:\\'"#
		guard sh("pgrep -f \(pattern)").status == 0 else { return }
		sh("pkill -TERM -f \(pattern)")
		Thread.sleep(forTimeInterval: 2)
		sh("pkill -KILL -f \(pattern)")
	}

	/// True when CrossOver was started (by us) with a different screen setup.
	func screenChangedSinceWine() -> Bool {
		guard wineRunning(), let saved = UserDefaults.standard.string(forKey: "wineScreenSig") else { return false }
		return saved != screenSignature()
	}

	// MARK: Launch

	func launch(_ game: Game, _ mode: Mode, force: Bool = false) {
		guard !busy else { return }
		if runningGame == game.id {
			message = "اللعبة مفتوحة هلق. سكّرها أول لتبدّل الوضع."
			return
		}
		if runningGame == nil {
			// No game open: Steam in either environment is just idling, so
			// close it for a clean start with the current screen.
			closeIdleWine(Runner(kind: "crossover", bottle: game.runner.bottle))
			closeIdleWine(Runner(kind: "sikarugir", bottle: game.runner.bottle))
			closeOrphanWine()
		}
		if let other = otherEnvironmentRunning(game.runner) {
			message = "⚠️ Steam مفتوح بـ\(other). سكّره كلياً أول، وبعدين شغّل من جديد."
			return
		}
		if externalScreen && !wineRunning() {
			let r = mode.external.resolution
			if ScreenMode.switchTo(width: r.width, height: r.height) == false {
				message = "⚠️ ما قدرت حوّل الشاشة لـ\(r.width)×\(r.height)"
			}
		}
		if !force && screenChangedSinceWine() {
			pending = (game, mode)
			return
		}
		if !wineRunning() {
			UserDefaults.standard.set(screenSignature(), forKey: "wineScreenSig")
		}
		busy = true
		defer { busy = false }

		let profile = externalScreen ? mode.external : mode.builtin
		var values = mode.settings
		let ini = game.configFormat == "ini"
		if ini {
			values["VIDEO.WIDTH"] = String(profile.resolution.width)
			values["VIDEO.HEIGHT"] = String(profile.resolution.height)
		}
		if !ini {
		values["r_mode_width"] = String(profile.resolution.width)
		values["r_mode_height"] = String(profile.resolution.height)
		// The game drops to t_limit_fps_inactive (30) whenever it loses focus;
		// keep it at the mode's own limit so a stray click doesn't halve the fps.
		if let fps = values["t_limit_fps"] { values["t_limit_fps_inactive"] = fps }
		let scale = String(format: "%.2f", profile.scale)
		values["r_scale_x"] = scale
		values["r_scale_y"] = scale
		}

		var notes: [String] = []
		if !game.configPath.isEmpty {
			do {
				if ini {
					try applyIni(path: game.configPath, seed: game.configSeed, values: values)
				} else {
					try applyConfig(path: game.configPath, values: values)
				}
				notes.append("✅ \(profile.resolution.width)×\(profile.resolution.height) · \(mode.name)")
			} catch {
				notes.append("⚠️ ما قدرت عدّل إعدادات اللعبة")
			}
		}

		if dashOn && game.id == "ets2" { ensureDash() }

		if game.usesWheel {
			if !wheelConnected { notes.append("⚠️ المقود مش موصول") }
			notes.append(ensureFFB() ? "✅ نظام المقود شغّال" : "❌ ما اشتغل نظام المقود")
		}

		switch game.runner.kind {
		case "crossover":
			let steam = #"C:\Program Files (x86)\Steam\steam.exe"#
			let cmd = "\(quote(Paths.crossoverWine)) --bottle \(quote(game.runner.bottle)) \(quote(steam)) -applaunch \(game.steamAppId) >/dev/null 2>&1 &"
			sh(cmd)
			notes.append("🚀 عم تفتح اللعبة...")
		case "sikarugir":
			guard hasWrapper(game.runner), let w = game.runner.wrapper else {
				notes.append("❌ ما لقيت بيئة Sikarugir")
				break
			}
			// AC is played from Content Manager, so Steam's own window isn't
			// needed: -silent keeps it in the tray, where its web UI stops
			// drawing and leaves the CPU to the game.
			let silent = game.id == "ac" ? "-silent " : ""
			setWrapperKey(game.runner, "Program Flags", "\(silent)-applaunch \(game.steamAppId)")
			// Run the wrapper's launcher directly: `open` sometimes does
			// nothing right after Wine was closed (macOS still thinks the
			// wrapper is running), and the game never starts.
			Garage.clearStaleWrapperLink()
			let launcher = Paths.expand(w) + "/Contents/MacOS/wineskinlauncher"
			let log = Paths.logs + "/sikarugir-launch.log"
			sh("{ date; env | grep -E '^(HOME|PATH|USER|TMPDIR)='; } >> \(quote(log)); nohup \(quote(launcher)) >> \(quote(log)) 2>&1 &")
			// Once Steam has read the flags, clear them, so opening the wrapper
			// by hand later just opens Steam instead of relaunching this game.
			if let plist = wrapperPlist(game.runner) {
				sh("(sleep 20; /usr/libexec/PlistBuddy -c \"Set ':Program Flags' ''\" \(quote(plist))) >/dev/null 2>&1 &")
			}
			notes.append("🚀 عم تفتح اللعبة من Sikarugir...")
		default:
			notes.append("❌ نوع التشغيل \(game.runner.kind) لسا مش مدعوم")
		}
		message = notes.joined(separator: "   ")
		refresh()
	}
}

@main
struct GarageApp: App {
	@StateObject private var garage = Garage()
	var body: some Scene {
		WindowGroup("الكراج") {
			ContentView().environmentObject(garage)
		}
		.windowResizability(.contentMinSize)
	}
}
