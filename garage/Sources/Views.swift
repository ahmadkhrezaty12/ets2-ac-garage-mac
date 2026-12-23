// The garage window: game banners with Steam's own art, an Assetto Corsa
// session builder (drift / race / practice, car, track) and the wheel and
// phone controls.

import AppKit
import SwiftUI

// MARK: - Look

enum Theme {
	static let bgTop = Color(red: 0.07, green: 0.075, blue: 0.09)
	static let bgBottom = Color(red: 0.11, green: 0.115, blue: 0.14)
	static let card = Color.white.opacity(0.05)
	static let stroke = Color.white.opacity(0.08)
	static let red = Color(red: 0.93, green: 0.16, blue: 0.20)
	static let orange = Color(red: 1.0, green: 0.55, blue: 0.15)
}

/// Steam's library art for a game, copied next to games.json the first time
/// it's seen so it survives Steam clearing its cache.
enum GameArt {
	static let dir = Paths.support + "/art"
	static let steamCache = Paths.expand(Paths.ets2Wrapper)
		+ "/Contents/SharedSupport/prefix/drive_c/Program Files (x86)/Steam/appcache/librarycache"

	static func path(_ appId: String, _ kind: String) -> String? {
		let fm = FileManager.default
		let ext = kind == "logo" ? "png" : "jpg"
		let mine = "\(dir)/\(appId)_\(kind).\(ext)"
		if fm.fileExists(atPath: mine) { return mine }
		let candidates = ["\(steamCache)/\(appId)_library_\(kind).\(ext)", "\(steamCache)/\(appId)/library_\(kind).\(ext)",
		                  "\(steamCache)/\(appId)_\(kind).\(ext)", "\(steamCache)/\(appId)/\(kind).\(ext)"]
		guard let src = candidates.first(where: { fm.fileExists(atPath: $0) }) else { return nil }
		try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
		try? fm.copyItem(atPath: src, toPath: mine)
		return fm.fileExists(atPath: mine) ? mine : src
	}
}

struct StatusPill: View {
	let ok: Bool
	let text: String
	var body: some View {
		HStack(spacing: 6) {
			Circle().fill(ok ? Color.green : Color.orange).frame(width: 7, height: 7)
			Text(text).font(.callout)
		}
		.padding(.horizontal, 10).padding(.vertical, 5)
		.background(Color.white.opacity(0.06), in: Capsule())
		.overlay(Capsule().stroke(Theme.stroke))
	}
}

/// "2554×1436" kept left-to-right inside Arabic text, without thousands commas.
func dims(_ w: Int, _ h: Int) -> String {
	"\u{2066}\(String(w))×\(String(h))\u{2069}"
}

/// Common name for the resolution the game actually renders at.
func qualityLabel(height h: Int) -> String {
	switch h {
	case 2000...: return "4K"
	case 1650..<2000: return "3K"
	case 1300..<1650: return "2K"
	case 1000..<1300: return "Full HD"
	default: return "HD"
	}
}

struct Card<Content: View>: View {
	@ViewBuilder var content: Content
	var body: some View {
		content
			.background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
			.overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.stroke))
			.clipShape(RoundedRectangle(cornerRadius: 18))
	}
}

/// The game's hero art with its logo, like Steam's library page.
struct GameBanner: View {
	@EnvironmentObject var garage: Garage
	let game: Game
	var height: CGFloat = 150
	var body: some View {
		ZStack(alignment: .bottomLeading) {
			if let p = GameArt.path(game.steamAppId, "hero"), let img = Thumbs.image(p) {
				Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
					.frame(maxWidth: .infinity).frame(height: height).clipped()
			} else {
				LinearGradient(colors: [Theme.bgBottom, Theme.bgTop], startPoint: .top, endPoint: .bottom).frame(height: height)
			}
			LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
			HStack(alignment: .bottom) {
				if let p = GameArt.path(game.steamAppId, "logo"), let img = Thumbs.image(p) {
					Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
						.frame(maxWidth: 260, maxHeight: 70, alignment: .bottomLeading)
						.shadow(radius: 6)
				} else {
					Text(game.name).font(.largeTitle.bold())
				}
				Spacer()
				let running = garage.runningGame == game.id
				Label(running ? "شغّالة هلق" : "جاهزة", systemImage: running ? "play.circle.fill" : "checkmark.circle")
					.font(.callout.bold())
					.padding(.horizontal, 10).padding(.vertical, 5)
					.background(running ? Color.green.opacity(0.85) : Color.black.opacity(0.45), in: Capsule())
			}
			.padding(14)
			.environment(\.layoutDirection, .leftToRight)
		}
		.frame(height: height)
	}
}

struct ModeButton: View {
	let mode: Mode
	let external: Bool
	var accent: Color = Theme.orange
	let action: () -> Void
	var body: some View {
		let p = external ? mode.external : mode.builtin
		Button(action: action) {
			VStack(alignment: .leading, spacing: 4) {
				Label(mode.name, systemImage: mode.symbol).font(.title3.bold()).foregroundStyle(accent)
				Text(mode.subtitle).font(.callout).foregroundStyle(.secondary)
				let rw = Int((Double(p.resolution.width) * p.scale).rounded())
				let rh = Int((Double(p.resolution.height) * p.scale).rounded())
				HStack(spacing: 6) {
					Text(qualityLabel(height: rh)).font(.caption.bold())
						.padding(.horizontal, 7).padding(.vertical, 2)
						.background(accent.opacity(0.25), in: Capsule())
					Text(verbatim: dims(rw, rh)).font(.caption).foregroundStyle(.secondary)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(14)
			.background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
			.overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.stroke))
			.contentShape(RoundedRectangle(cornerRadius: 12))
		}
		.buttonStyle(.plain)
	}
}

// MARK: - ETS2

struct ETS2Card: View {
	@EnvironmentObject var garage: Garage
	let game: Game
	var body: some View {
		Card {
			VStack(alignment: .leading, spacing: 0) {
				GameBanner(game: game)
				VStack(alignment: .leading, spacing: 12) {
					HStack {
						Text("اختار الوضع وانطلق").font(.headline).foregroundStyle(.secondary)
						Spacer()
						if garage.hasWrapper(game.runner) {
							Picker("", selection: Binding(
								get: { game.runner.kind },
								set: { garage.setRunner(game.id, $0) })) {
								Text("CrossOver").tag("crossover")
								Text("مجاني").tag("sikarugir")
							}
							.pickerStyle(.segmented).frame(width: 170)
							.disabled(garage.runningGame == game.id)
						}
					}
					HStack(spacing: 12) {
						ForEach(game.modes) { mode in
							ModeButton(mode: mode, external: garage.externalScreen) { garage.launch(game, mode) }
								.disabled(garage.busy)
						}
					}
				}
				.padding(16)
			}
		}
	}
}

// MARK: - Assetto Corsa

@MainActor
final class ACStore: ObservableObject {
	@Published var cars: [ACCar] = []
	@Published var tracks: [ACTrack] = []
	@Published var session = ACSession.load() { didSet { session.save() } }
	@Published var loaded = false

	func scan() {
		DispatchQueue.global(qos: .userInitiated).async {
			let c = ACContent.cars(), t = ACContent.tracks()
			DispatchQueue.main.async {
				self.cars = c
				self.tracks = t
				// An older pick may be a drag strip, which the list now hides.
				if let cur = t.first(where: { $0.id == self.session.track }), cur.isDrag,
				   let ok = t.first(where: { $0.id == "ks_black_cat_county/layout_long" }) ?? t.first(where: { !$0.isDrag }) {
					self.session.track = ok.id
				}
				self.loaded = true
			}
		}
	}

	var car: ACCar? { cars.first { $0.id == session.car } }
	var track: ACTrack? { tracks.first { $0.id == session.track } }

	/// Picking drift with a non-drift car or track nudges to sensible ones.
	func setKind(_ k: ACKind) {
		session.kind = k
		if k == .drift {
			if car?.isDrift != true, let d = cars.first(where: { $0.isDrift }) { session.car = d.id; session.skin = nil }
			if track?.isDrift != true, let d = tracks.first(where: { $0.isDrift }) { session.track = d.id }
		}
	}
}

struct KindTile: View {
	let kind: ACKind
	let selected: Bool
	let action: () -> Void
	var body: some View {
		Button(action: action) {
			VStack(spacing: 6) {
				Image(systemName: kind.symbol).font(.system(size: 22, weight: .semibold))
				Text(kind.title).font(.headline)
			}
			.frame(maxWidth: .infinity).padding(.vertical, 12)
			.foregroundStyle(selected ? Color.white : Color.secondary)
			.background(selected ? Theme.red : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
			.overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Color.clear : Theme.stroke))
			.contentShape(RoundedRectangle(cornerRadius: 12))
		}
		.buttonStyle(.plain)
	}
}

struct PreviewTile: View {
	let title: String
	let caption: String
	let image: String?
	var overlay: String? = nil
	let action: () -> Void
	var body: some View {
		Button(action: action) {
			ZStack(alignment: .bottomLeading) {
				Group {
					if let p = image, let img = Thumbs.image(p) {
						Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
					} else {
						Color.white.opacity(0.05)
					}
				}
				.frame(height: 150).frame(maxWidth: .infinity).clipped()
				if let o = overlay, let img = Thumbs.image(o) {
					Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
						.frame(width: 90, height: 90).padding(8)
						.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
						.shadow(radius: 4)
				}
				LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom)
				VStack(alignment: .leading, spacing: 2) {
					Text(caption).font(.caption.bold()).foregroundStyle(.white.opacity(0.7))
					Text(title).font(.headline).foregroundStyle(.white).lineLimit(1)
				}
				.padding(10)
				.environment(\.layoutDirection, .leftToRight)
			}
			.frame(height: 150)
			.clipShape(RoundedRectangle(cornerRadius: 12))
			.overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.stroke))
			.overlay(alignment: .topLeading) {
				Label("غيّر", systemImage: "arrow.triangle.2.circlepath").font(.caption.bold())
					.padding(.horizontal, 8).padding(.vertical, 4)
					.background(.black.opacity(0.55), in: Capsule()).padding(8)
			}
			.contentShape(RoundedRectangle(cornerRadius: 12))
		}
		.buttonStyle(.plain)
	}
}

struct OptionRow<Content: View>: View {
	let title: String
	let symbol: String
	@ViewBuilder var content: Content
	var body: some View {
		HStack(spacing: 10) {
			Label(title, systemImage: symbol).font(.callout).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
			content
			Spacer(minLength: 0)
		}
	}
}

struct ACCard: View {
	@EnvironmentObject var garage: Garage
	@StateObject private var store = ACStore()
	@State private var pickCar = false
	@State private var pickTrack = false
	let game: Game

	var body: some View {
		Card {
			VStack(alignment: .leading, spacing: 0) {
				GameBanner(game: game)
				VStack(alignment: .leading, spacing: 14) {
					HStack(spacing: 10) {
						ForEach(ACKind.allCases) { k in
							KindTile(kind: k, selected: store.session.kind == k) { store.setKind(k) }
						}
					}
					HStack(spacing: 12) {
						PreviewTile(title: store.car?.name ?? "اختار سيارة", caption: "السيارة",
						            image: store.car?.preview(skin: store.session.skin)) { pickCar = true }
						PreviewTile(title: store.track?.name ?? "اختار حلبة", caption: "الحلبة",
						            image: store.track?.preview, overlay: store.track?.outline) { pickTrack = true }
					}
					options
					HStack(spacing: 10) {
						launchButton
						Button { garage.openContentManager() } label: {
							Label("Content Manager", systemImage: "wrench.and.screwdriver")
								.font(.headline).padding(.vertical, 12).padding(.horizontal, 16)
								.background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
								.overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.stroke))
								.contentShape(RoundedRectangle(cornerRadius: 12))
						}
						.buttonStyle(.plain)
						.disabled(garage.busy || garage.runningGame == "ac")
						.help("يفتح Content Manager للمودات والسيارات والإعدادات")
					}
				}
				.padding(16)
			}
		}
		.onAppear { if !store.loaded { store.scan() } }
		.sheet(isPresented: $pickCar) {
			CarPicker(store: store, done: { pickCar = false })
				.environment(\.layoutDirection, .rightToLeft)
		}
		.sheet(isPresented: $pickTrack) {
			TrackPicker(store: store, done: { pickTrack = false })
				.environment(\.layoutDirection, .rightToLeft)
		}
	}

	@ViewBuilder var options: some View {
		VStack(alignment: .leading, spacing: 10) {
			if let car = store.car, car.skins.count > 1 {
				OptionRow(title: "اللون", symbol: "paintpalette") {
					Picker("", selection: Binding(
						get: { store.session.skin ?? car.skins[0] },
						set: { store.session.skin = $0 })) {
						ForEach(car.skins, id: \.self) { Text($0.replacingOccurrences(of: "_", with: " ")).tag($0) }
					}
					.frame(maxWidth: 260)
				}
			}
			if store.session.kind == .race {
				OptionRow(title: "المنافسين", symbol: "person.3") {
					Stepper(value: $store.session.opponents, in: 0...min(15, max(0, (store.track?.pitboxes ?? 8) - 1))) {
						Text("\(store.session.opponents) سيارات").monospacedDigit()
					}
					Text("كل سيارة زيادة بتتقّل عالجهاز").font(.caption).foregroundStyle(.secondary)
				}
				OptionRow(title: "عدد اللفات", symbol: "arrow.clockwise") {
					Stepper(value: $store.session.laps, in: 1...30) { Text("\(store.session.laps) لفات").monospacedDigit() }
				}
			}
			OptionRow(title: "الغيار", symbol: "gearshape.2") {
				Picker("", selection: $store.session.paddles) {
					Text("بالبادلات").tag(true)
					Text("أوتوماتيك").tag(false)
				}
				.pickerStyle(.segmented).frame(width: 220)
			}
			OptionRow(title: "الوقت", symbol: "sun.max") {
				Picker("", selection: $store.session.time) {
					ForEach(ACTime.allCases) { Text($0.title).tag($0) }
				}
				.pickerStyle(.segmented).frame(width: 220)
			}
			OptionRow(title: "الجودة", symbol: "sparkles") {
				Picker("", selection: $store.session.quality) {
					ForEach(game.modes) { Text($0.name).tag($0.id) }
				}
				.pickerStyle(.segmented).frame(width: 220)
				if let m = game.modes.first(where: { $0.id == store.session.quality }) {
					Text(m.subtitle).font(.caption).foregroundStyle(.secondary)
				}
			}
		}
	}

	var launchButton: some View {
		Button {
			garage.launchAC(store.session, cars: store.cars, tracks: store.tracks)
		} label: {
			HStack {
				Image(systemName: garage.busy ? "hourglass" : "flag.checkered")
				Text(garage.busy ? "عم يجهّز…" : "انطلق · \(store.session.kind.title)").font(.title3.bold())
			}
			.frame(maxWidth: .infinity).padding(.vertical, 12)
			.foregroundStyle(.white)
			.background(Theme.red.opacity(garage.busy ? 0.5 : 1), in: RoundedRectangle(cornerRadius: 12))
			.contentShape(RoundedRectangle(cornerRadius: 12))
		}
		.buttonStyle(.plain)
		.disabled(garage.busy || !store.loaded || garage.runningGame == "ac")
		.keyboardShortcut(.return, modifiers: [.command])
	}
}

// MARK: - Pickers

struct PickerShell<Content: View>: View {
	let title: String
	@Binding var search: String
	@Binding var driftOnly: Bool
	let done: () -> Void
	@ViewBuilder var content: Content
	var body: some View {
		VStack(spacing: 12) {
			HStack {
				Text(title).font(.title2.bold())
				Spacer()
				Toggle("دريفت بس", isOn: $driftOnly).toggleStyle(.switch)
				TextField("ابحث…", text: $search).textFieldStyle(.roundedBorder).frame(width: 220)
				Button("تم", action: done).keyboardShortcut(.cancelAction)
			}
			ScrollView { content.padding(.vertical, 4) }
		}
		.padding(18)
		.frame(minWidth: 820, minHeight: 560)
		.background(LinearGradient(colors: [Theme.bgTop, Theme.bgBottom], startPoint: .top, endPoint: .bottom))
	}
}

struct GridTile: View {
	let title: String
	let subtitle: String
	let image: String?
	let selected: Bool
	var badge: String? = nil
	let action: () -> Void
	var body: some View {
		Button(action: action) {
			VStack(alignment: .leading, spacing: 6) {
				ZStack(alignment: .topTrailing) {
					Group {
						if let p = image, let img = Thumbs.image(p) {
							Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
						} else { Color.white.opacity(0.05) }
					}
					.frame(height: 110).frame(maxWidth: .infinity).clipped()
					if let b = badge {
						Text(b).font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 3)
							.background(Theme.red, in: Capsule()).padding(6)
					}
				}
				.clipShape(RoundedRectangle(cornerRadius: 10))
				Text(title).font(.callout.bold()).lineLimit(1)
				Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
			}
			.padding(8)
			.background(selected ? Theme.red.opacity(0.25) : Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
			.overlay(RoundedRectangle(cornerRadius: 14).stroke(selected ? Theme.red : Theme.stroke, lineWidth: selected ? 2 : 1))
			.contentShape(RoundedRectangle(cornerRadius: 14))
			.environment(\.layoutDirection, .leftToRight)
		}
		.buttonStyle(.plain)
	}
}

struct CarPicker: View {
	@ObservedObject var store: ACStore
	let done: () -> Void
	@State private var search = ""
	@State private var driftOnly = false
	var list: [ACCar] {
		store.cars.filter { c in
			(!driftOnly || c.isDrift) &&
			(search.isEmpty || c.name.localizedCaseInsensitiveContains(search) || c.brand.localizedCaseInsensitiveContains(search))
		}
	}
	var body: some View {
		PickerShell(title: "السيارات (\(list.count))", search: $search, driftOnly: $driftOnly, done: done) {
			LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), spacing: 12)], spacing: 12) {
				ForEach(list) { c in
					GridTile(title: c.name, subtitle: c.brand, image: c.preview(skin: nil),
					         selected: c.id == store.session.car, badge: c.isDrift ? "DRIFT" : nil) {
						store.session.car = c.id
						store.session.skin = nil
						done()
					}
				}
			}
		}
		.onAppear { driftOnly = store.session.kind == .drift }
	}
}

struct TrackPicker: View {
	@ObservedObject var store: ACStore
	let done: () -> Void
	@State private var search = ""
	@State private var driftOnly = false
	var list: [ACTrack] {
		store.tracks.filter { t in
			// Drag strips are a straight line into a wall: no use for drift,
			// race or practice.
			!t.isDrag && (!driftOnly || t.isDrift) && (search.isEmpty || t.name.localizedCaseInsensitiveContains(search))
		}
	}
	var body: some View {
		PickerShell(title: "الحلبات (\(list.count))", search: $search, driftOnly: $driftOnly, done: done) {
			LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
				ForEach(list) { t in
					GridTile(title: t.name, subtitle: "\(t.pitboxes) سيارة كحد أقصى", image: t.preview,
					         selected: t.id == store.session.track, badge: t.isDrift ? "DRIFT" : nil) {
						store.session.track = t.id
						done()
					}
				}
			}
		}
		.onAppear { driftOnly = store.session.kind == .drift }
	}
}

// MARK: - Phone dashboard

/// A QR code for a URL, drawn crisp (no smoothing) at the given size.
func qrImage(_ text: String, size: CGFloat) -> NSImage? {
	guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
	f.setValue(Data(text.utf8), forKey: "inputMessage")
	f.setValue("M", forKey: "inputCorrectionLevel")
	guard let ci = f.outputImage else { return nil }
	let scale = max(1, floor(size / ci.extent.width))
	let scaled = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
	let rep = NSCIImageRep(ciImage: scaled)
	let img = NSImage(size: rep.size)
	img.addRepresentation(rep)
	return img
}

struct PhoneDashRow: View {
	@EnvironmentObject var garage: Garage
	@State private var showQR = false
	var body: some View {
		HStack(spacing: 10) {
			Image(systemName: "iphone.gen3").foregroundStyle(.secondary)
			Toggle("شاشة الموبايل", isOn: Binding(get: { garage.dashOn }, set: { garage.setDash($0) }))
				.toggleStyle(.switch)
			if garage.dashOn {
				if garage.dashURL.isEmpty {
					Text("عم يشتغل…").font(.callout).foregroundStyle(.secondary)
				} else {
					Text(verbatim: garage.dashURL).font(.callout.monospaced()).textSelection(.enabled)
						.environment(\.layoutDirection, .leftToRight)
					Button("QR") { showQR = true }
						.popover(isPresented: $showQR) {
							VStack(spacing: 10) {
								if let img = qrImage(garage.dashURL, size: 260) {
									Image(nsImage: img).interpolation(.none).resizable().frame(width: 260, height: 260)
								}
								Text("امسحه بكاميرا الموبايل (لازم يكون عنفس الواي فاي)").font(.callout)
								Text(verbatim: garage.dashURL).font(.caption.monospaced()).foregroundStyle(.secondary)
							}
							.padding(16)
						}
					StatusPill(ok: garage.dashLive, text: garage.dashLive ? "عم توصل بيانات اللعبة" : "ناطر اللعبة")
					if let p = garage.adbPhone {
						StatusPill(ok: true, text: "📱 \(p) موصول لاسلكياً · افتح localhost:8800")
					} else if let v = garage.vpnName {
						StatusPill(ok: false, text: "⚠️ \(v) شغّال عالماك وعم يمنع الموبايل")
					}
				}
			}
			Spacer()
		}
	}
}

// MARK: - Window

struct TopBar: View {
	@EnvironmentObject var garage: Garage
	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			HStack(alignment: .center, spacing: 12) {
				Image(systemName: "steeringwheel").font(.system(size: 28, weight: .bold)).foregroundStyle(Theme.red)
				VStack(alignment: .leading, spacing: 0) {
					Text("الكراج").font(.largeTitle.bold())
					Text("PXN V10 Pro · \(garage.externalScreen ? garage.screenName : "شاشة الماك")")
						.font(.callout).foregroundStyle(.secondary)
				}
				Spacer()
				Toggle("عدّاد الفريمات", isOn: Binding(get: { garage.hudOn }, set: { garage.setHUD($0) }))
					.toggleStyle(.switch)
				Button { garage.openSteam() } label: {
					Label("Steam", systemImage: "gamecontroller.fill").font(.headline)
						.padding(.horizontal, 14).padding(.vertical, 8)
						.background(Color(red: 0.11, green: 0.16, blue: 0.25), in: Capsule())
						.overlay(Capsule().stroke(Color(red: 0.4, green: 0.75, blue: 1).opacity(0.5)))
				}
				.buttonStyle(.plain)
				.help("يفتح شباك Steam (تبع Sikarugir)")
			}
			HStack(spacing: 8) {
				StatusPill(ok: garage.wheelConnected, text: garage.wheelConnected ? "المقود موصول" : "المقود مش موصول")
				StatusPill(ok: garage.ffbRunning, text: garage.ffbRunning ? "نظام المقود شغّال" : "نظام المقود واقف")
				Spacer()
				Image(systemName: "dial.medium").foregroundStyle(.secondary)
				Text("قوة المقود").font(.callout).foregroundStyle(.secondary)
				Slider(value: $garage.strength, in: 20...100, step: 5) { editing in
					if !editing { garage.applyStrength() }
				}
				.frame(width: 200)
				Text("\(Int(garage.strength))%").font(.callout.monospacedDigit()).frame(width: 44)
			}
			PhoneDashRow()
		}
	}
}

struct ContentView: View {
	@EnvironmentObject var garage: Garage
	var body: some View {
		ZStack {
			LinearGradient(colors: [Theme.bgTop, Theme.bgBottom], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
			VStack(alignment: .leading, spacing: 14) {
				TopBar()
				ScrollView {
					VStack(spacing: 18) {
						ForEach(garage.library.games) { g in
							if g.id == "ac" { ACCard(game: g) } else { ETS2Card(game: g) }
						}
					}
					.padding(.bottom, 8)
				}
				if !garage.message.isEmpty {
					HStack {
						Text(garage.message).font(.callout)
						Spacer()
					}
					.padding(12)
					.background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
					.overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.stroke))
				}
			}
			.padding(20)
		}
		.preferredColorScheme(.dark)
		.tint(Theme.red)
		.frame(minWidth: 900, minHeight: 720)
		.alert("غيّرت الشاشة؟", isPresented: Binding(
			get: { garage.pending != nil },
			set: { if !$0 { garage.pending = nil } })) {
			Button("شغّل رغم هيك") {
				if let (g, m) = garage.pending { garage.pending = nil; garage.launch(g, m, force: true) }
			}
			Button("إلغاء", role: .cancel) { garage.pending = nil }
		} message: {
			Text("Wine مفتوح من قبل ما تغيّر الشاشة، فاللعبة ممكن تطلع ممطوطة أو مكبّرة. الأفضل تسكّر Steam وCrossOver وتشغّل من جديد.")
		}
		.environment(\.layoutDirection, .rightToLeft)
	}
}
