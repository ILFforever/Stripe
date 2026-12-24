//
//  VolumeViewController.swift
//  MTMR
//
//  The volume slider, for the current output device. It follows changes made
//  anywhere, and the device when another is chosen.
//
//    { "type": "volume", "image": { … } }   // "image": a knob of your own
//

import AppKit
import AudioToolbox // kAudioHardwareServiceDeviceProperty_VirtualMainVolume
import CoreAudio

class VolumeViewController: SliderBarItem, TearDownable {
    private var deviceWatcher: AudioOutputs.Watcher?
    private var volumeWatcher: AudioOutputs.VolumeWatcher?

    override var level: Float {
        get { VolumeViewController.getInputGain() }
        set { VolumeViewController.writer.set(newValue) }
    }

    init(identifier: NSTouchBarItem.Identifier, image: NSImage? = nil) {
        super.init(identifier: identifier, name: "Volume", icons: ("speaker.fill", "speaker.wave.3.fill"), knob: image)
        volumeWatcher = AudioOutputs.VolumeWatcher { [weak self] in self?.showLevel() }
        volumeWatcher?.follow(AudioOutputs.currentID)
        deviceWatcher = AudioOutputs.Watcher { [weak self] in
            self?.volumeWatcher?.follow(AudioOutputs.currentID)
            self?.showLevel()
        }
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func tearDown() {
        deviceWatcher?.stop()
        deviceWatcher = nil
        volumeWatcher?.stop()
        volumeWatcher = nil
    }

    // MARK: The output's level

    /// For sliders: setting the volume and mute takes long enough (tens of
    /// milliseconds on an M1) to make a drag stutter on the main thread.
    static let writer = LatestValueWriter(label: "com.ilfforever.stripe.volume") { _ = setInputGain($0) }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioOutputs.address(selector, scope: kAudioDevicePropertyScopeOutput)
    }

    /// 0...1; a half when the device has no volume to read.
    static func getInputGain() -> Float32 {
        var volume: Float32 = 0.5
        var size = UInt32(MemoryLayout<Float32>.size)
        var property = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        AudioObjectGetPropertyData(AudioOutputs.currentID, &property, 0, nil, &size, &volume)
        return volume
    }

    /// Sets the volume; 0 mutes, anything else unmutes.
    static func setInputGain(_ volume: Float32) -> OSStatus {
        let device = AudioOutputs.currentID
        var muted: UInt32 = volume == 0 ? 1 : 0
        var mute = address(kAudioDevicePropertyMute)
        // Only written when it changes: it's as slow as the volume itself.
        var wasMuted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectGetPropertyData(device, &mute, 0, nil, &size, &wasMuted) != noErr || wasMuted != muted {
            AudioObjectSetPropertyData(device, &mute, 0, nil, UInt32(MemoryLayout<UInt32>.size), &muted)
        }

        var level = volume
        var property = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        return AudioObjectSetPropertyData(device, &property, 0, nil, UInt32(MemoryLayout<Float32>.size), &level)
    }
}
