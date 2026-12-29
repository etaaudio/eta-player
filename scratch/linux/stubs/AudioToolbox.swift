@_exported import Foundation
public typealias CFURL = URL; public typealias CFDictionary = NSDictionary; public typealias OSStatus = Int32
public final class AF {}; public typealias AudioFileID = AF
public let noErr: Int32 = 0
public struct AudioStreamBasicDescription { public var mSampleRate = 0.0, mFormatID: UInt32 = 0, mFormatFlags: UInt32 = 0, mChannelsPerFrame: UInt32 = 0; public init() {} }
public enum Perm { case readPermission }
public let kAudioFilePropertyDataFormat = 1, kAudioFilePropertyEstimatedDuration = 2, kAudioFilePropertyInfoDictionary = 3
public let kAFInfoDictionary_Title = "t", kAFInfoDictionary_Artist = "a", kAFInfoDictionary_Album = "l", kAudioFormatLinearPCM: UInt32 = 1, kAudioFormatFlagIsFloat: UInt32 = 1
public func AudioFileOpenURL(_ u: URL, _ p: Perm, _ h: Int, _ f: inout AudioFileID?) -> Int32 { if FileManager.default.isReadableFile(atPath: u.path) { f = AF(); return 0 }; return 1 }
public func AudioFileClose(_ f: AudioFileID) {}
@discardableResult public func AudioFileGetProperty(_ f: AudioFileID, _ p: Int, _ s: inout UInt32, _ d: UnsafeMutableRawPointer) -> Int32 {
    if p == kAudioFilePropertyDataFormat { let a = d.assumingMemoryBound(to: AudioStreamBasicDescription.self); a.pointee.mSampleRate = 44100; a.pointee.mFormatID = 1; a.pointee.mChannelsPerFrame = 1; return 0 }
    if p == kAudioFilePropertyEstimatedDuration { d.assumingMemoryBound(to: Double.self).pointee = 0.1; return 0 }
    return 1
}
