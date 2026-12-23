// MirrorCam: streams chosen pieces of the game screen (the cab's left/right
// mirrors, or anything else) to the phone as MJPEG over HTTP on port 8801.
//
//   GET  /snapshot.jpg            the whole game screen, to pick a region on
//   GET  /stream/<name>.mjpg      live video of region <name> (left/right/rear)
//   GET  /regions                 saved regions (JSON)
//   POST /region/<name>?x=&y=&w=&h=   save a region (fractions of the screen)
//
// Regions live in ~/Library/Application Support/Garage/mirrors.json.
// A region is only captured while a phone is watching it.

import AppKit
import CoreImage
import Foundation
import Network
import ScreenCaptureKit

let port: UInt16 = 8801
let fps = 24
let maxSide = 720.0
let configPath = FileManager.default.homeDirectoryForCurrentUser.path
	+ "/Library/Application Support/Garage/mirrors.json"

struct Region: Codable { var x, y, w, h: Double }

func loadRegions() -> [String: Region] {
	guard let d = FileManager.default.contents(atPath: configPath),
	      let r = try? JSONDecoder().decode([String: Region].self, from: d) else { return [:] }
	return r
}

func saveRegions(_ r: [String: Region]) {
	try? FileManager.default.createDirectory(
		atPath: (configPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
	if let d = try? JSONEncoder().encode(r) { FileManager.default.createFile(atPath: configPath, contents: d) }
}

let ciContext = CIContext(options: [.useSoftwareRenderer: false])

func jpeg(_ image: CIImage, quality: Double = 0.6) -> Data? {
	ciContext.jpegRepresentation(of: image, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
	                             options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: quality])
}

/// The screen the game is on: the external one when connected.
func gameDisplay() async throws -> SCDisplay {
	let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
	if let ext = content.displays.first(where: { CGDisplayIsBuiltin($0.displayID) == 0 }) { return ext }
	guard let any = content.displays.first else { throw NSError(domain: "mirror", code: 1) }
	return any
}

// MARK: - One live region

final class Capturer: NSObject, SCStreamOutput, SCStreamDelegate {
	let name: String
	let queue: DispatchQueue
	private var stream: SCStream?
	private var clients: [ObjectIdentifier: NWConnection] = [:]
	private var idleSince: Date?

	init(name: String) {
		self.name = name
		self.queue = DispatchQueue(label: "mirror.\(name)")
	}

	func add(_ c: NWConnection) {
		queue.async {
			self.clients[ObjectIdentifier(c)] = c
			self.idleSince = nil
			if self.stream == nil { self.start() }
		}
	}

	func restart() {
		queue.async {
			guard self.stream != nil else { return }
			self.stop()
			self.start()
		}
	}

	private func start() {
		guard let r = loadRegions()[name] else { return }
		Task {
			do {
				let display = try await gameDisplay()
				let rect = CGRect(x: r.x * Double(display.width), y: r.y * Double(display.height),
				                  width: r.w * Double(display.width), height: r.h * Double(display.height))
				let scale = min(1.0, maxSide / max(rect.width * 2, rect.height * 2)) * 2  // points -> pixels, capped
				let cfg = SCStreamConfiguration()
				cfg.sourceRect = rect
				cfg.width = max(32, Int(rect.width * scale))
				cfg.height = max(32, Int(rect.height * scale))
				cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
				cfg.pixelFormat = kCVPixelFormatType_32BGRA
				cfg.showsCursor = false
				cfg.queueDepth = 3
				let filter = SCContentFilter(display: display, excludingWindows: [])
				let s = SCStream(filter: filter, configuration: cfg, delegate: self)
				try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
				try await s.startCapture()
				queue.async { self.stream = s }
				log("\(name): streaming \(cfg.width)x\(cfg.height)")
			} catch {
				log("\(name): capture failed: \(error.localizedDescription)")
				queue.async { self.dropAll() }
			}
		}
	}

	private func stop() {
		let s = stream
		stream = nil
		Task { try? await s?.stopCapture() }
	}

	private func dropAll() {
		for c in clients.values { c.cancel() }
		clients.removeAll()
	}

	func stream(_ stream: SCStream, didStopWithError error: Error) {
		log("\(name): stopped: \(error.localizedDescription)")
		queue.async { self.stream = nil; self.dropAll() }
	}

	func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
		guard type == .screen, sb.isValid,
		      let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
		      let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
		      let pb = sb.imageBuffer else { return }
		if clients.isEmpty {
			if idleSince == nil { idleSince = Date() }
			if Date().timeIntervalSince(idleSince!) > 5 { stop() }
			return
		}
		guard let data = jpeg(CIImage(cvPixelBuffer: pb)) else { return }
		var head = "--frame\r\nContent-Type: image/jpeg\r\nContent-Length: \(data.count)\r\n\r\n".data(using: .utf8)!
		head.append(data)
		head.append("\r\n".data(using: .utf8)!)
		for (id, c) in clients {
			c.send(content: head, completion: .contentProcessed { [weak self] err in
				if err != nil { self?.queue.async { self?.clients[id] = nil; c.cancel() } }
			})
		}
	}
}

// MARK: - HTTP

var capturers: [String: Capturer] = [:]
let capLock = NSLock()

func capturer(_ name: String) -> Capturer {
	capLock.lock(); defer { capLock.unlock() }
	if let c = capturers[name] { return c }
	let c = Capturer(name: name)
	capturers[name] = c
	return c
}

func log(_ s: String) {
	let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
	print("\(f.string(from: Date())) \(s)")
	fflush(stdout)
}

let cors = "Access-Control-Allow-Origin: *\r\nAccess-Control-Allow-Methods: GET, POST, OPTIONS\r\n"

func reply(_ c: NWConnection, _ status: String, _ type: String, _ body: Data) {
	var d = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\n\(cors)Connection: close\r\n\r\n".data(using: .utf8)!
	d.append(body)
	c.send(content: d, completion: .contentProcessed { _ in c.cancel() })
}

func handle(_ c: NWConnection, _ request: String) {
	let first = request.split(separator: "\r\n").first.map(String.init) ?? ""
	let parts = first.split(separator: " ")
	guard parts.count >= 2 else { c.cancel(); return }
	let method = String(parts[0])
	let comps = URLComponents(string: String(parts[1])) ?? URLComponents()
	let path = comps.path
	let q = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })

	if method == "OPTIONS" { reply(c, "204 No Content", "text/plain", Data()); return }

	if path == "/regions" {
		let d = (try? JSONEncoder().encode(loadRegions())) ?? Data("{}".utf8)
		reply(c, "200 OK", "application/json", d)
	} else if path.hasPrefix("/region/"), method == "POST" {
		let name = String(path.dropFirst("/region/".count))
		guard let x = Double(q["x"] ?? ""), let y = Double(q["y"] ?? ""),
		      let w = Double(q["w"] ?? ""), let h = Double(q["h"] ?? ""), w > 0.005, h > 0.005 else {
			reply(c, "400 Bad Request", "text/plain", Data("bad region".utf8)); return
		}
		var all = loadRegions()
		all[name] = Region(x: max(0, x), y: max(0, y), w: min(1, w), h: min(1, h))
		saveRegions(all)
		capturer(name).restart()
		log("region \(name) = \(all[name]!)")
		reply(c, "200 OK", "application/json", Data("{\"ok\":true}".utf8))
	} else if path == "/snapshot.jpg" {
		Task {
			do {
				let display = try await gameDisplay()
				let cfg = SCStreamConfiguration()
				let k = min(1.0, 1280.0 / Double(display.width))
				cfg.width = Int(Double(display.width) * k)
				cfg.height = Int(Double(display.height) * k)
				cfg.showsCursor = false
				let img = try await SCScreenshotManager.captureImage(
					contentFilter: SCContentFilter(display: display, excludingWindows: []), configuration: cfg)
				let data = jpeg(CIImage(cgImage: img), quality: 0.7) ?? Data()
				reply(c, "200 OK", "image/jpeg", data)
			} catch {
				log("snapshot failed: \(error.localizedDescription)")
				reply(c, "503 Service Unavailable", "text/plain", Data("no screen permission".utf8))
			}
		}
	} else if path.hasPrefix("/stream/"), path.hasSuffix(".mjpg") {
		let name = String(path.dropFirst("/stream/".count).dropLast(".mjpg".count))
		guard loadRegions()[name] != nil else {
			reply(c, "404 Not Found", "text/plain", Data("no region".utf8)); return
		}
		let head = "HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=frame\r\nCache-Control: no-store\r\n\(cors)Connection: close\r\n\r\n"
		c.send(content: head.data(using: .utf8), completion: .contentProcessed { err in
			if err == nil { capturer(name).add(c) } else { c.cancel() }
		})
	} else if path == "/ping" {
		reply(c, "200 OK", "text/plain", Data("mirror".utf8))
	} else {
		reply(c, "404 Not Found", "text/plain", Data())
	}
}

let listener = try! NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)
listener.newConnectionHandler = { c in
	c.start(queue: .global())
	c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, _ in
		guard let data, let req = String(data: data, encoding: .utf8) else { c.cancel(); return }
		handle(c, req)
	}
}
listener.start(queue: .global())
log("MirrorCam listening on :\(port)")

// Ask for screen-recording permission up front so the prompt appears at start.
if ProcessInfo.processInfo.environment["MIRROR_NO_PROMPT"] == nil && !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }

NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
