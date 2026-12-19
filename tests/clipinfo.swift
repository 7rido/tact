import AVFoundation
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let asset = AVURLAsset(url: url)
let sem = DispatchSemaphore(value: 0)
Task {
    let d = (try? await asset.load(.duration))?.seconds ?? -1
    let tracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
    let size = tracks.first != nil ? ((try? await tracks[0].load(.naturalSize)) ?? .zero) : .zero
    let fps = tracks.first != nil ? ((try? await tracks[0].load(.nominalFrameRate)) ?? 0) : 0
    let playable = (try? await asset.load(.isPlayable)) ?? false
    print("playable \(playable) duration \(String(format: "%.2f", d)) s video tracks \(tracks.count) size \(Int(size.width))x\(Int(size.height)) nominal fps \(String(format: "%.1f", fps))")
    sem.signal()
}
sem.wait()
