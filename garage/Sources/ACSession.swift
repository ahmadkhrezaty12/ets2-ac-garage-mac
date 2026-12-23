// Assetto Corsa straight from the garage: pick drift / race / practice, a car
// and a track, and the garage writes race.ini + assists.ini and starts acs.exe
// itself (Steam stays hidden, Content Manager isn't needed).

import AppKit
import Foundation

// MARK: - Content on disk

struct ACCar: Identifiable, Hashable {
	let id: String          // folder name, what race.ini wants
	let name: String
	let brand: String
	let skins: [String]
	var isDrift: Bool { id.contains("drift") || name.lowercased().contains("drift") }
	func preview(skin: String?) -> String {
		let s = skin ?? skins.first ?? ""
		return "\(ACContent.root)/cars/\(id)/skins/\(s)/preview.jpg"
	}
}

struct ACTrack: Identifiable, Hashable {
	let folder: String
	let layout: String      // "" when the track has a single layout
	let name: String
	let pitboxes: Int
	var id: String { layout.isEmpty ? folder : "\(folder)/\(layout)" }
	var isDrift: Bool { id.lowercased().contains("drift") }
	var isDrag: Bool { folder.lowercased().contains("drag") }
	private var ui: String { "\(ACContent.root)/tracks/\(folder)/ui" + (layout.isEmpty ? "" : "/\(layout)") }
	var preview: String { ui + "/preview.png" }
	var outline: String { ui + "/outline.png" }
}

enum ACContent {
	static let root = Paths.acDir + "/content"

	/// Reads "key": "value" (or a bare number) from Kunos' ui json files,
	/// which often contain raw newlines and won't pass a strict JSON parser.
	static func field(_ key: String, in text: String) -> String? {
		let pattern = "\"\(key)\"\\s*:\\s*\"?([^\"\\n,}]*)"
		guard let r = text.range(of: pattern, options: .regularExpression) else { return nil }
		let m = String(text[r])
		guard let colon = m.firstIndex(of: ":") else { return nil }
		return m[m.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t\""))
	}

	static func read(_ path: String) -> String {
		guard let d = FileManager.default.contents(atPath: path) else { return "" }
		return String(decoding: d, as: UTF8.self)
	}

	static func hasKN5(_ dir: String) -> Bool {
		((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).contains { $0.lowercased().hasSuffix(".kn5") }
	}

	/// Cars that are really installed. DLC the player hasn't downloaded only
	/// ships its ui folder, without models (.kn5) or data.
	static func cars() -> [ACCar] {
		let fm = FileManager.default
		let dir = root + "/cars"
		let ids = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
		return ids.compactMap { id -> ACCar? in
			let base = dir + "/" + id
			guard fm.fileExists(atPath: base + "/data.acd") || fm.fileExists(atPath: base + "/data"),
			      hasKN5(base) else { return nil }
			let ui = read(base + "/ui/ui_car.json")
			let skins = ((try? fm.contentsOfDirectory(atPath: base + "/skins")) ?? [])
				.filter { !$0.hasPrefix(".") }.sorted()
			guard !skins.isEmpty else { return nil }
			return ACCar(id: id, name: field("name", in: ui) ?? id, brand: field("brand", in: ui) ?? "", skins: skins)
		}
		.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
	}

	static func tracks() -> [ACTrack] {
		let fm = FileManager.default
		let dir = root + "/tracks"
		let folders = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
		var out: [ACTrack] = []
		for f in folders {
			let base = dir + "/" + f
			let ui = base + "/ui"
			let subs = ((try? fm.contentsOfDirectory(atPath: ui)) ?? []).filter {
				var isDir: ObjCBool = false
				return fm.fileExists(atPath: ui + "/" + $0, isDirectory: &isDir) && isDir.boolValue
					&& fm.fileExists(atPath: ui + "/" + $0 + "/ui_track.json")
			}
			if subs.isEmpty {
				guard fm.fileExists(atPath: ui + "/ui_track.json"), hasKN5(base) else { continue }
				let t = read(ui + "/ui_track.json")
				out.append(ACTrack(folder: f, layout: "", name: field("name", in: t) ?? f,
				                   pitboxes: Int(field("pitboxes", in: t) ?? "") ?? 8))
			} else {
				// Layout tracks keep their models in the track root or in models_*.ini.
				guard hasKN5(base) else { continue }
				for l in subs.sorted() {
					let t = read(ui + "/" + l + "/ui_track.json")
					out.append(ACTrack(folder: f, layout: l, name: field("name", in: t) ?? "\(f) \(l)",
					                   pitboxes: Int(field("pitboxes", in: t) ?? "") ?? 8))
				}
			}
		}
		return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
	}
}

/// Small image cache so the pickers don't reread previews on every redraw.
enum Thumbs {
	nonisolated(unsafe) static let cache = NSCache<NSString, NSImage>()
	static func image(_ path: String) -> NSImage? {
		if let i = cache.object(forKey: path as NSString) { return i }
		guard let i = NSImage(contentsOfFile: path) else { return nil }
		cache.setObject(i, forKey: path as NSString)
		return i
	}
}

// MARK: - Session

enum ACKind: String, Codable, CaseIterable, Identifiable {
	case drift, race, practice
	var id: String { rawValue }
	var title: String {
		switch self {
		case .drift: return "دريفت"
		case .race: return "سباق"
		case .practice: return "تدريب"
		}
	}
	var symbol: String {
		switch self {
		case .drift: return "tornado"
		case .race: return "flag.checkered"
		case .practice: return "stopwatch"
		}
	}
}

enum ACTime: String, Codable, CaseIterable, Identifiable {
	case morning, noon, sunset
	var id: String { rawValue }
	var title: String {
		switch self {
		case .morning: return "صبح"
		case .noon: return "ضهر"
		case .sunset: return "غروب"
		}
	}
	/// Local time on the track, in hours.
	var hours: Double {
		switch self {
		case .morning: return 9
		case .noon: return 12
		case .sunset: return 17.4    // golden hour on the equinox
		}
	}
	/// AC's sun angle: 16 per hour away from 13:00.
	var sunAngle: Double {
		switch self {
		case .morning: return -64   // 09:00
		case .noon: return -16      // 12:00
		case .sunset: return 70     // 17:25, the warm light the reels use
		}
	}
}

struct ACSession: Codable, Equatable {
	var kind: ACKind = .drift
	var car = "bmw_m3_e30_drift"
	var skin: String?
	var track = "drift"
	var opponents = 5
	var laps = 3
	var paddles = true
	var time: ACTime = .noon
	var quality = "smooth"

	static let key = "acSession"
	static func load() -> ACSession {
		guard let d = UserDefaults.standard.data(forKey: key),
		      let s = try? JSONDecoder().decode(ACSession.self, from: d) else { return ACSession() }
		return s
	}
	func save() {
		if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Self.key) }
	}
}

// MARK: - INI documents (race.ini)

/// Section-ordered INI kept as raw lines, enough to rewrite race.ini without
/// losing what we don't touch (weather, wind, grip...).
struct IniDoc {
	var sections: [(name: String, lines: [String])] = []

	init(text: String) {
		var cur: (String, [String]) = ("", [])
		for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
			let t = raw.trimmingCharacters(in: .whitespaces)
			if t.hasPrefix("[") && t.hasSuffix("]") {
				if !cur.0.isEmpty || !cur.1.isEmpty { sections.append((cur.0, cur.1)) }
				cur = (String(t.dropFirst().dropLast()), [])
			} else if !t.isEmpty {
				cur.1.append(t)
			}
		}
		if !cur.0.isEmpty || !cur.1.isEmpty { sections.append((cur.0, cur.1)) }
	}

	mutating func remove(where match: (String) -> Bool) { sections.removeAll { match($0.name) } }

	mutating func set(_ section: String, _ key: String, _ value: String) {
		let line = "\(key)=\(value)"
		if let i = sections.firstIndex(where: { $0.name == section }) {
			if let j = sections[i].lines.firstIndex(where: { $0.split(separator: "=", maxSplits: 1).first.map(String.init)?.trimmingCharacters(in: .whitespaces) == key }) {
				sections[i].lines[j] = line
			} else {
				sections[i].lines.append(line)
			}
		} else {
			sections.append((section, [line]))
		}
	}

	mutating func removeKeys(_ section: String, prefix: String) {
		guard let i = sections.firstIndex(where: { $0.name == section }) else { return }
		sections[i].lines.removeAll { $0.hasPrefix(prefix) }
	}

	func value(_ section: String, _ key: String) -> String? {
		sections.first { $0.name == section }?.lines.first { $0.hasPrefix(key + "=") }
			.map { String($0.dropFirst(key.count + 1)) }
	}

	var text: String {
		sections.map { s in (s.name.isEmpty ? [] : ["[\(s.name)]"]) + s.lines + [""] }
			.flatMap { $0 }.joined(separator: "\r\n")
	}
}

enum ACFiles {
	static let cfg = Paths.home + "/Documents/Assetto Corsa/cfg"
	static let race = cfg + "/race.ini"
	static let assists = cfg + "/assists.ini"

	/// Used when race.ini doesn't exist yet.
	static let baseRace = """
	[HEADER]
	VERSION=2
	[RACE]
	AI_LEVEL=90
	FIXED_SETUP=0
	PENALTIES=0
	JUMP_START_PENALTY=0
	[OPTIONS]
	USE_MPH=0
	[LIGHTING]
	SUN_ANGLE=-16
	TIME_MULT=1.0
	CLOUD_SPEED=0.200
	[TEMPERATURE]
	AMBIENT=22
	ROAD=28
	[WEATHER]
	NAME=3_clear
	[WIND]
	SPEED_KMH_MIN=0
	SPEED_KMH_MAX=0
	DIRECTION_DEG=0
	[DYNAMIC_TRACK]
	SESSION_START=100
	RANDOMNESS=0
	LAP_GAIN=1
	SESSION_TRANSFER=100
	[GROOVE]
	VIRTUAL_LAPS=10
	MAX_LAPS=30
	STARTING_LAPS=0
	[REPLAY]
	ACTIVE=0
	[REMOTE]
	ACTIVE=0
	[RESTART]
	ACTIVE=0
	[BENCHMARK]
	ACTIVE=0
	[GHOST_CAR]
	RECORDING=0
	PLAYING=0
	LOAD=0
	FILE=
	ENABLED=0
	"""

	static let aiNames = ["Karim", "Omar", "Rami", "Sami", "Tarek", "Nadim", "Fadi", "Bassel", "Hadi",
	                      "Wael", "Ziad", "Jad", "Majd", "Rayan", "Yousef", "Adam"]

	/// Writes race.ini for the session. Returns the number of cars on track.
	@discardableResult
	static func writeRace(_ s: ACSession, car: ACCar, track: ACTrack, driver: String) throws -> Int {
		try FileManager.default.createDirectory(atPath: cfg, withIntermediateDirectories: true)
		let existing = (try? String(contentsOfFile: race, encoding: .utf8)) ?? baseRace
		var doc = IniDoc(text: existing)
		doc.remove { $0.hasPrefix("CAR_") || $0.hasPrefix("SESSION_") }
		for k in ["BENCHMARK", "REPLAY", "REMOTE", "RESTART"] { doc.set(k, "ACTIVE", "0") }

		let skin = s.skin.flatMap { car.skins.contains($0) ? $0 : nil } ?? car.skins[0]
		let ai = s.kind == .race ? max(0, min(s.opponents, track.pitboxes - 1, 15)) : 0
		let cars = ai + 1

		doc.set("RACE", "MODEL", car.id)
		doc.set("RACE", "MODEL_CONFIG", "")
		doc.set("RACE", "SKIN", skin)
		doc.set("RACE", "TRACK", track.folder)
		doc.set("RACE", "CONFIG_TRACK", track.layout)
		doc.set("RACE", "CARS", String(cars))
		doc.set("RACE", "AI_LEVEL", "90")
		doc.set("RACE", "DRIFT_MODE", s.kind == .drift ? "1" : "0")
		doc.set("RACE", "RACE_LAPS", s.kind == .race ? String(s.laps) : "0")
		doc.set("RACE", "PENALTIES", "0")
		doc.set("RACE", "FIXED_SETUP", "0")
		doc.set("RACE", "JUMP_START_PENALTY", "0")

		doc.set("LIGHTING", "SUN_ANGLE", String(format: "%.2f", s.time.sunAngle))
		doc.set("LIGHTING", "TIME_MULT", "1.0")
		// CSP's weather ignores SUN_ANGLE unless these are there (Content
		// Manager writes them); without them it uses the clock and you can
		// end up driving at night.
		doc.set("LIGHTING", "__CM_UNCLAMPED_SUN_ANGLE", String(format: "%.2f", s.time.sunAngle))
		// CSP reads the time of day straight from __CM_DATE, as track-local
		// time written as if it were UTC: today's UTC midnight + the hour.
		var utc = Calendar(identifier: .gregorian)
		utc.timeZone = TimeZone(identifier: "UTC")!
		// Sol lights the track for the real date and place, so a "sunset"
		// hour would be night in November. Use the September equinox, when
		// day and night are equal everywhere and the hours mean the same on
		// every track.
		var parts = utc.dateComponents([.year], from: Date())
		parts.month = 9; parts.day = 22
		let midnight = utc.date(from: parts) ?? utc.startOfDay(for: Date())
		doc.set("LIGHTING", "__CM_DATE", String(Int(midnight.timeIntervalSince1970 + s.time.hours * 3600)))
		doc.set("LIGHTING", "__CM_DATE_USE_TIME", "0")
		// Content Manager leaves the last track's location here; CSP would
		// put the sun where that track is, so drop it and let the track's own
		// data decide.
		doc.removeKeys("LIGHTING", prefix: "__TRACK_")

		var player = ["MODEL=-", "MODEL_CONFIG=", "SKIN=\(skin)", "SETUP=", "BALLAST=0", "RESTRICTOR=0",
		              "DRIVER_NAME=\(driver)", "NATIONALITY=", "NATION_CODE="]
		if s.kind == .race { player.append("AI_LEVEL=100") }
		doc.sections.append(("CAR_0", player))
		for i in 0..<ai {
			let sk = car.skins[(i + 1) % car.skins.count]
			doc.sections.append(("CAR_\(i + 1)", [
				"MODEL=\(car.id)", "MODEL_CONFIG=", "SKIN=\(sk)", "SETUP=", "BALLAST=0", "RESTRICTOR=0",
				"AI_LEVEL=\(85 + (i * 3) % 15)", "AI_AGGRESSION=0",
				"DRIVER_NAME=\(aiNames[i % aiNames.count])", "NATIONALITY=", "NATION_CODE=",
			]))
		}

		switch s.kind {
		case .drift:
			doc.sections.append(("SESSION_0", ["NAME=Drift", "TYPE=6", "DURATION_MINUTES=0", "LAPS=0",
			                                   "SPAWN_SET=START", "STARTING_POSITION=1"]))
		case .race:
			doc.sections.append(("SESSION_0", ["NAME=Quick Race", "TYPE=3", "DURATION_MINUTES=0",
			                                   "LAPS=\(s.laps)", "SPAWN_SET=START", "STARTING_POSITION=\(cars)"]))
		case .practice:
			doc.sections.append(("SESSION_0", ["NAME=Practice", "TYPE=1", "DURATION_MINUTES=0", "LAPS=0",
			                                   "SPAWN_SET=PIT", "STARTING_POSITION=1"]))
		}
		try doc.text.write(toFile: race, atomically: true, encoding: .utf8)
		return cars
	}

	/// Drift turns every aid off; race and practice keep ABS and traction
	/// control. Gears follow the paddles choice; the clutch is always automatic.
	static func writeAssists(_ s: ACSession) throws {
		let drift = s.kind == .drift
		let text = """
		[ASSISTS]
		IDEAL_LINE=0
		AUTO_BLIP=1
		STABILITY_CONTROL=0
		AUTO_BRAKE=0
		AUTO_SHIFTER=\(s.paddles ? 0 : 1)
		ABS=\(drift ? 0 : 1)
		TRACTION_CONTROL=\(drift ? 0 : 1)
		AUTO_CLUTCH=1
		VISUALDAMAGE=\(drift ? 0 : 1)
		DAMAGE=0
		FUEL_RATE=0
		TYRE_WEAR=\(drift ? 0 : 1)
		TYRE_BLANKETS=1
		SLIPSTREAM=1
		"""
		try text.replacingOccurrences(of: "\n", with: "\r\n").write(toFile: assists, atomically: true, encoding: .utf8)
	}

	/// The player's name: whatever the last race.ini used, else "Player".
	static func driverName() -> String {
		guard let t = try? String(contentsOfFile: race, encoding: .utf8) else { return "Player" }
		let n = IniDoc(text: t).value("CAR_0", "DRIVER_NAME") ?? ""
		return n.isEmpty ? "Player" : n
	}
}

// MARK: - Launch

extension Garage {
	var sikarugir: Runner { Runner(kind: "sikarugir", bottle: "ETS2", wrapper: Paths.ets2Wrapper) }
	var wrapperLauncher: String { Paths.expand(Paths.ets2Wrapper) + "/Contents/MacOS/wineskinlauncher" }

	/// Sikarugir links drive_c/users/crossover while Wine runs and removes it
	/// on a clean exit. When Wine is killed the link stays, and the next cold
	/// start fails ("couldn't be saved … already exists") and quits at once.
	nonisolated static func clearStaleWrapperLink() {
		let link = Paths.expand(Paths.ets2Wrapper) + "/Contents/SharedSupport/prefix/drive_c/users/crossover"
		let fm = FileManager.default
		guard sh("pgrep -f '/Sikarugir/.*/bin/wineserver'").status != 0 else { return }
		if (try? fm.destinationOfSymbolicLink(atPath: link)) != nil, !fm.fileExists(atPath: link) {
			try? fm.removeItem(atPath: link)
		}
	}

	func sikarugirRunning() -> Bool { sh("pgrep -f '/Sikarugir/.*/bin/wineserver'").status == 0 }
	func steamUIRunning() -> Bool { sh("pgrep -f 'steamwebhelper'").status == 0 }

	/// Under Wine, Steam sometimes misses Assetto Corsa exiting and keeps it
	/// marked as running; every new acs.exe then quits at once. True when
	/// Steam's last word on the game isn't "removed" and no acs.exe is alive.
	func steamThinksACRunning() -> Bool {
		let log = Paths.expand(Paths.ets2Wrapper)
			+ "/Contents/SharedSupport/prefix/drive_c/Program Files (x86)/Steam/logs/console_log.txt"
		guard let d = FileManager.default.contents(atPath: log) else { return false }
		let tail = String(decoding: d.suffix(200_000), as: UTF8.self)
		// Even when Steam logs the game as removed, a second acs.exe in the
		// same Steam session quits at once under Wine. So: has this Steam
		// (since its last startup line) already run the game?
		let lines = tail.components(separatedBy: "\n")
		let start = lines.lastIndex(where: { $0.contains("System startup time") }) ?? 0
		let ranGame = lines[start...].contains { $0.contains("Game process added : AppID") }  // any game, ETS2 included
		let gameAlive = sh("pgrep -f 'acs[.]exe|eurotrucks2[.]exe'").status == 0
		return ranGame && !gameAlive
	}

	/// Opens Steam's window (starting Steam in Sikarugir if it isn't up).
	func openSteam() {
		if let other = otherEnvironmentRunning(sikarugir) {
			message = "⚠️ Steam مفتوح بـ\(other). سكّره كلياً أول."
			return
		}
		if !sikarugirRunning() {
			closeOrphanWine()
			Garage.clearStaleWrapperLink()
			UserDefaults.standard.set(screenSignature(), forKey: "wineScreenSig")
		}
		setWrapperKey(sikarugir, "Program Flags", "")
		sh("nohup \(quote(wrapperLauncher)) >/dev/null 2>&1 &")
		message = sikarugirRunning() ? "🟢 فتحت شباك Steam" : "🟢 عم يفتح Steam… (بياخد شي 30 ثانية)"
	}

	nonisolated static let toolsDir = Paths.expand(Paths.ets2Wrapper) + "/Contents/SharedSupport/prefix/drive_c/garage-tools"

	/// Writes the two .bat files the garage starts AC through.
	nonisolated static func ensureLaunchScripts() {
		try? FileManager.default.createDirectory(atPath: toolsDir, withIntermediateDirectories: true)
		for (name, exe) in [("run-acs", "acs.exe"), ("run-cm", "AssettoCorsa.exe")] {
			let bat = "@echo off\r\ncd /d \"C:\\Program Files (x86)\\Steam\\steamapps\\common\\assettocorsa\"\r\n"
				+ "set SteamAppId=244210\r\nset SteamGameId=244210\r\nstart \"\" \(exe)\r\n"
			try? bat.write(toFile: "\(toolsDir)/\(name).bat", atomically: true, encoding: .utf8)
		}
	}

	/// Opens Content Manager (for mods, cars and settings), Steam hidden.
	func openContentManager() {
		guard !busy else { return }
		if runningGame == "ac" { message = "Assetto Corsa مفتوحة هلق."; return }
		if let other = otherEnvironmentRunning(sikarugir) {
			message = "⚠️ Steam مفتوح بـ\(other). سكّره كلياً أول."
			return
		}
		if sikarugirRunning() && steamThinksACRunning() { closeIdleWine(sikarugir) }
		if !sikarugirRunning() {
			closeOrphanWine()
			Garage.clearStaleWrapperLink()
			UserDefaults.standard.set(screenSignature(), forKey: "wineScreenSig")
		}
		Garage.ensureLaunchScripts()
		_ = ensureFFB()
		busy = true
		let needSteam = !steamUIRunning()
		if needSteam { setWrapperKey(sikarugir, "Program Flags", "-silent") }
		message = needSteam ? "⏳ عم يفتح Steam مخفي، وبعدين Content Manager…" : "🧰 عم يفتح Content Manager…"
		let launcher = wrapperLauncher, plist = wrapperPlist(sikarugir) ?? ""
		DispatchQueue.global(qos: .userInitiated).async {
			if needSteam {
				sh("nohup \(quote(launcher)) >/dev/null 2>&1 &")
				var waited = 0
				while waited < 120 && sh("pgrep -f 'steamwebhelper'").status != 0 { Thread.sleep(forTimeInterval: 2); waited += 2 }
				Thread.sleep(forTimeInterval: 10)
				sh("/usr/libexec/PlistBuddy -c \"Set ':Program Flags' ''\" \(quote(plist))")
			}
			sh("nohup \(quote(launcher)) 'C:\\garage-tools\\run-cm.bat' >/dev/null 2>&1 &")
			var up = false
			for _ in 0..<20 { Thread.sleep(forTimeInterval: 2); if sh("pgrep -f 'AssettoCorsa[.]exe'").status == 0 { up = true; break } }
			DispatchQueue.main.async {
				self.busy = false
				self.message = up ? "🧰 Content Manager مفتوح (لا تكبس Save بصفحة Controls)" : "❌ Content Manager ما فتح، جرّب كمان مرة"
				self.refresh()
			}
		}
	}

	/// Starts the chosen session directly in acs.exe.
	func launchAC(_ s: ACSession, cars: [ACCar], tracks: [ACTrack]) {
		guard !busy else { return }
		guard let game = library.games.first(where: { $0.id == "ac" }) else { return }
		if runningGame == "ac" {
			message = "Assetto Corsa مفتوحة هلق. سكّرها أول (Esc ← Exit) وبعدين انطلق من جديد."
			return
		}
		guard let car = cars.first(where: { $0.id == s.car }) else { message = "❌ اختار سيارة"; return }
		guard let track = tracks.first(where: { $0.id == s.track }) else { message = "❌ اختار حلبة"; return }
		if let other = otherEnvironmentRunning(sikarugir) {
			message = "⚠️ Steam مفتوح بـ\(other). سكّره كلياً أول."
			return
		}
		let mode = game.modes.first { $0.id == s.quality } ?? game.modes[0]

		// A Wine that was started before the screens changed keeps the old
		// screen size, and a Steam that lost track of the last game refuses
		// the next one; when it's only idling, start it over.
		if sikarugirRunning() && runningGame == nil && (screenChangedSinceWine() || steamThinksACRunning()) {
			closeIdleWine(sikarugir)
		}
		if !sikarugirRunning() {
			closeOrphanWine()
			Garage.clearStaleWrapperLink()
			if externalScreen {
				let r = mode.external.resolution
				_ = ScreenMode.switchTo(width: r.width, height: r.height)
			}
			UserDefaults.standard.set(screenSignature(), forKey: "wineScreenSig")
		}

		busy = true
		var notes: [String] = []
		let profile = externalScreen ? mode.external : mode.builtin
		var values = mode.settings
		values["VIDEO.WIDTH"] = String(profile.resolution.width)
		values["VIDEO.HEIGHT"] = String(profile.resolution.height)
		do {
			try applyIni(path: game.configPath, seed: game.configSeed, values: values)
			try ACFiles.writeRace(s, car: car, track: track, driver: ACFiles.driverName())
			try ACFiles.writeAssists(s)
			notes.append("✅ \(s.kind.title) · \(car.name) · \(track.name)")
		} catch {
			busy = false
			message = "❌ ما قدرت جهّز ملفات اللعبة: \(error.localizedDescription)"
			return
		}
		if !wheelConnected { notes.append("⚠️ المقود مش موصول") }
		notes.append(ensureFFB() ? "✅ نظام المقود" : "❌ نظام المقود ما اشتغل")
		s.save()

		let needSteam = !steamUIRunning()
		if needSteam { setWrapperKey(sikarugir, "Program Flags", "-silent") }
		notes.append(needSteam ? "⏳ عم يفتح Steam مخفي…" : "🚀 عم تفتح اللعبة…")
		message = notes.joined(separator: "   ")

		let launcher = wrapperLauncher
		let plist = wrapperPlist(sikarugir) ?? ""
		Garage.ensureLaunchScripts()
		// Through a script that enters the game folder and names the app:
		// started any other way, acs.exe asks Steam to relaunch it, and
		// Steam's Play opens Content Manager instead of the session.
		let acs = #"C:\garage-tools\run-acs.bat"#
		let summary = notes.dropLast().joined(separator: "   ")
		DispatchQueue.global(qos: .userInitiated).async {
			if needSteam {
				sh("nohup \(quote(launcher)) >/dev/null 2>&1 &")
				// Steam must be signed in before the game asks it for the
				// licence: wait for its UI process, then give it a moment more.
				var waited = 0
				while waited < 120 && sh("pgrep -f 'steamwebhelper'").status != 0 {
					Thread.sleep(forTimeInterval: 2); waited += 2
				}
				Thread.sleep(forTimeInterval: 15)
				sh("/usr/libexec/PlistBuddy -c \"Set ':Program Flags' ''\" \(quote(plist))")
			}
			var started = false
			for _ in 0..<2 where !started {
				sh("nohup \(quote(launcher)) \(quote(acs)) >/dev/null 2>&1 &")
				for _ in 0..<15 {
					Thread.sleep(forTimeInterval: 2)
					if sh("pgrep -f 'acs[.]exe'").status == 0 { started = true; break }
				}
			}
			DispatchQueue.main.async {
				self.busy = false
				self.message = summary + (started ? "   🏁 اللعبة عم تفتح" : "   ❌ اللعبة ما فتحت، جرّب كمان مرة")
				self.refresh()
			}
		}
	}
}
