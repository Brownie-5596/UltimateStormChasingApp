import Foundation
import UIKit
import AVFoundation
import GameController
import ChaseLogCore

/// Hardware ways to mark (spec 06; see docs/research/06-chase-tab.md):
/// - Keys from a Bluetooth shutter remote, presenter clicker or keyboard (Return, Enter, space, Page Up/Down,
///   arrow keys), read through GameController's keyboard so they work on any screen of the app. Only while the app
///   is in front. A shutter remote's "Android" / second button usually sends Return.
/// - Opt-in: any volume change (a shutter remote's iOS button sends volume up). This only *reads* the volume; it never
///   sets it or touches the audio session, so each press really nudges the volume one step, and nothing happens at
///   full volume.
@MainActor
final class MarkSources {
    var onMark: ((MarkSource) -> Void)?
    private var keyboardOn = false
    private var volumeOn = false
    private var editing = 0
    private var lastKeyMark = Date.distantPast
    private var lastVolumeMark = Date.distantPast
    private var volumeObservation: NSKeyValueObservation?
    private var observers: [NSObjectProtocol] = []

    nonisolated static let markKeys: Set<GCKeyCode> = [.returnOrEnter, .keypadEnter, .spacebar, .pageDown, .pageUp, .rightArrow, .downArrow, .leftArrow, .upArrow]

    init() {
        let nc = NotificationCenter.default
        // Don't mark while you're typing (Return and space belong to the text box then).
        for name in [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in ChaseLog.shared.markSources.editing += 1 }
            })
        }
        for name in [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in
                    let s = ChaseLog.shared.markSources
                    s.editing = max(0, s.editing - 1)
                    s.lastKeyMark = Date() // the Return that ended editing isn't a mark
                }
            })
        }
        observers.append(nc.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { _ in
            Task { @MainActor in ChaseLog.shared.markSources.attachKeyboard() }
        })
    }

    func configure(_ s: ChaseLogSettings) {
        if s.keyboardMarks != keyboardOn {
            keyboardOn = s.keyboardMarks
            attachKeyboard()
        }
        if s.volumeMarks != volumeOn {
            volumeOn = s.volumeMarks
            volumeOn ? startVolume() : stopVolume()
        }
    }

    var keyboardConnected: Bool { GCKeyboard.coalesced != nil }

    /// A key press from anywhere: the on-screen hidden shortcut buttons call this too (deduplicated).
    func keyPressed() {
        guard keyboardOn, editing == 0 else { return }
        let now = Date()
        guard now.timeIntervalSince(lastKeyMark) > 0.8 else { return }
        lastKeyMark = now
        onMark?(.key)
    }

    private func attachKeyboard() {
        guard let input = GCKeyboard.coalesced?.keyboardInput else { return }
        if keyboardOn {
            input.keyChangedHandler = { _, _, code, pressed in
                guard pressed, MarkSources.markKeys.contains(code) else { return }
                Task { @MainActor in ChaseLog.shared.markSources.keyPressed() }
            }
        } else {
            input.keyChangedHandler = nil
        }
    }

    private func startVolume() {
        volumeObservation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new, .old]) { _, change in
            guard let new = change.newValue, let old = change.oldValue, new != old else { return }
            Task { @MainActor in ChaseLog.shared.markSources.volumeChanged() }
        }
    }

    private func stopVolume() {
        volumeObservation?.invalidate()
        volumeObservation = nil
    }

    private func volumeChanged() {
        let now = Date()
        guard volumeOn, now.timeIntervalSince(lastVolumeMark) > 0.4 else { return }
        lastVolumeMark = now
        onMark?(.volume)
    }
}
