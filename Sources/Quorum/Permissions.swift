import AVFoundation
import AppKit
import QuorumCore
import ServiceManagement
import SwiftUI

@MainActor
enum Permissions {
    static var microphone: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }

    static func askMicrophone() async -> AVAuthorizationStatus {
        _ = await AVCaptureDevice.requestAccess(for: .audio)
        return microphone
    }

    static func openMicrophone() { open("Privacy_Microphone") }
    static func openSystemAudio() { open("Privacy_AudioCapture") }
    static func openSoundInput() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension?input")!) }

    private static func open(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }

    /// Turning it on asks macOS for the calendar; it stays off when the user says no.
    static func calendarSwitch(_ model: AppModel) -> Binding<Bool> {
        Binding(get: { model.settings.useCalendar && Agenda.isAllowed }, set: { on in
            guard on else { return model.settings.useCalendar = false }
            Task {
                model.settings.useCalendar = await Agenda.ask()
                if !model.settings.useCalendar { open("Privacy_Calendars") }
            }
        })
    }
}

@MainActor
enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    /// Returns what macOS made of it.
    static func set(_ on: Bool, _ model: AppModel) -> Bool {
        guard on != isOn else { return on }
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { model.alert = error.localizedDescription }
        return isOn
    }
}
