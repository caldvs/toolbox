import Foundation

/// Remembers where the last ⌘⇧V cycle stopped, so a cycle started again soon after (say, after
/// switching to the window you meant to paste in) begins on that clip instead of the newest one.
struct CycleMemory {
    static let window: TimeInterval = 10

    private var clipID: UUID?
    /// The newest clip when the cycle ended. If something new is copied after that, the memory is dropped.
    private var topID: UUID?
    private var endedAt = Date.distantPast

    /// Called when a cycle ends, pasted or cancelled. Stopping on the newest clip forgets.
    mutating func ended(on index: Int, clips: [Clip], at now: Date = Date()) {
        guard index > 0, clips.indices.contains(index) else { forget(); return }
        clipID = clips[index].id
        topID = clips.first?.id
        endedAt = now
    }

    mutating func forget() { clipID = nil; topID = nil }

    /// Where a new cycle should start: the remembered clip if it's recent and still there, else 0.
    func startIndex(in clips: [Clip], at now: Date = Date()) -> Int {
        guard let clipID, now.timeIntervalSince(endedAt) <= Self.window,
              let index = clips.firstIndex(where: { $0.id == clipID }) else { return 0 }
        // A fresh copy since then means you've moved on; "Move pasted clip to top" puts it at 0 anyway.
        guard clips.first?.id == topID || index == 0 else { return 0 }
        return index
    }
}
