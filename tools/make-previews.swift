// Run from the source folder after ./build.sh:
// swift tools/make-previews.swift [output-directory]
// Uses the real SwiftUI overlay with fixtures only. No hardware reads or microphone capture.
import Foundation
import ImageIO
import UniformTypeIdentifiers

let files = FileManager.default
let cwd = URL(fileURLWithPath: files.currentDirectoryPath)
let destination = CommandLine.arguments.count > 1 ? URL(fileURLWithPath: CommandLine.arguments[1]) : cwd.appendingPathComponent("assets")
try files.createDirectory(at: destination, withIntermediateDirectories: true)
let binary = cwd.appendingPathComponent("dist/Audio Bubble.app/Contents/MacOS/AudioBubble")
let temporary = files.temporaryDirectory.appendingPathComponent("AudioBubbleSynthetic-\(UUID().uuidString)")
try files.createDirectory(at: temporary, withIntermediateDirectories: true)
defer { try? files.removeItem(at: temporary) }

func render(_ path: URL, level: Double, caption: Bool) throws {
    let process = Process()
    process.executableURL = binary
    process.arguments = ["--snapshot", path.path, "--generic-preview", "--preview-level", String(level)] + (caption ? ["--preview-caption"] : [])
    process.standardOutput = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw NSError(domain: "PreviewRender", code: Int(process.terminationStatus)) }
}
try render(destination.appendingPathComponent("Audio-Bubble-UI.png"), level: 0.55, caption: false)
let count = 40
let gifURL = destination.appendingPathComponent("Audio-Bubble-Simulated-Meter.gif")
guard let gif = CGImageDestinationCreateWithURL(gifURL as CFURL, UTType.gif.identifier as CFString, count, nil) else { fatalError("Cannot create GIF") }
CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
for frame in 0..<count {
    let phase = Double(frame) / Double(count) * 2 * Double.pi
    let level = 0.06 + 0.88 * pow((sin(phase - Double.pi / 2) + 1) / 2, 1.2)
    let png = temporary.appendingPathComponent("frame-\(frame).png")
    try render(png, level: level, caption: true)
    guard let source = CGImageSourceCreateWithURL(png as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fatalError("Cannot read frame") }
    CGImageDestinationAddImage(gif, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary)
}
guard CGImageDestinationFinalize(gif) else { fatalError("Cannot finalize GIF") }
print("Created generic UI screenshot and 4-second synthetic meter demo (no audio).")
