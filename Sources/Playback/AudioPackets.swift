import AudioToolbox
import CoreMedia
import Foundation

/// AudioFileStream invokes both callbacks synchronously inside parse().
/// Compressed samples stay in small, time-indexed buffers for precise seeks.
final class AudioPackets {
  private var stream: AudioFileStreamID?
  private var format: CMAudioFormatDescription?
  private var rate: CMTimeScale = 0
  private var framesPerPacket = 0
  private var frames: Int64 = 0
  private var failure: Error?
  private var received = 0
  private(set) var buffers: [CMSampleBuffer] = []
  var duration: Double { rate > 0 ? Double(frames) / Double(rate) : 0 }

  deinit {
    if let stream { AudioFileStreamClose(stream) }
  }

  func parse(_ chunk: Data) throws {
    guard !chunk.isEmpty, chunk.count <= TrackBuffer.limit - received else {
      throw AudioFailure.tooLarge
    }
    received += chunk.count
    if stream == nil {
      let status = AudioFileStreamOpen(
        Unmanaged.passUnretained(self).toOpaque(),
        { context, id, property, _ in
          guard property == kAudioFileStreamProperty_ReadyToProducePackets else { return }
          let parser = Unmanaged<AudioPackets>.fromOpaque(context).takeUnretainedValue()
          do { try parser.configure(id) } catch { parser.failure = error }
        },
        { context, size, count, bytes, descriptions in
          let parser = Unmanaged<AudioPackets>.fromOpaque(context).takeUnretainedValue()
          guard parser.failure == nil else { return }
          do {
            try parser.accept(bytes, size: Int(size), count: Int(count), packets: descriptions)
          } catch { parser.failure = error }
        }, kAudioFileM4AType, &stream)
      guard status == noErr else { throw AudioFailure.invalidAudio }
    }
    guard let stream else { throw AudioFailure.invalidAudio }
    let result = chunk.withUnsafeBytes { bytes in
      AudioFileStreamParseBytes(stream, UInt32(chunk.count), bytes.baseAddress!, [])
    }
    if let failure { throw failure }
    guard result == noErr else { throw AudioFailure.invalidAudio }
  }

  private func configure(_ stream: AudioFileStreamID) throws {
    var info = AudioStreamBasicDescription()
    var size = UInt32(MemoryLayout.size(ofValue: info))
    guard
      AudioFileStreamGetProperty(stream, kAudioFileStreamProperty_DataFormat, &size, &info)
        == noErr,
      let sampleRate = CMTimeScale(exactly: info.mSampleRate), (8000...192000).contains(sampleRate),
      (1...8).contains(info.mChannelsPerFrame), (1...4096).contains(info.mFramesPerPacket)
    else { throw AudioFailure.invalidAudio }
    let key = kAudioFileStreamProperty_MagicCookieData
    var cookieSize: UInt32 = 0
    AudioFileStreamGetPropertyInfo(stream, key, &cookieSize, nil)
    guard cookieSize <= 65536 else { throw AudioFailure.invalidAudio }
    var cookie = Data(count: Int(cookieSize))
    if !cookie.isEmpty {
      let status = cookie.withUnsafeMutableBytes {
        AudioFileStreamGetProperty(stream, key, &cookieSize, $0.baseAddress!)
      }
      guard status == noErr else { throw AudioFailure.invalidAudio }
    }
    let status = cookie.withUnsafeBytes { bytes in
      CMAudioFormatDescriptionCreate(
        allocator: nil, asbd: &info, layoutSize: 0, layout: nil,
        magicCookieSize: bytes.count, magicCookie: bytes.baseAddress, extensions: nil,
        formatDescriptionOut: &format)
    }
    guard status == noErr else { throw AudioFailure.invalidAudio }
    rate = sampleRate
    framesPerPacket = Int(info.mFramesPerPacket)
  }

  private func accept(
    _ bytes: UnsafeRawPointer, size: Int, count: Int,
    packets: UnsafePointer<AudioStreamPacketDescription>?
  ) throws {
    guard let packets, let format, count > 0, count <= size, size <= TrackBuffer.limit else {
      throw AudioFailure.invalidAudio
    }
    // The AAC clock counts decoded frames, independent of container indexes.
    for start in stride(from: 0, to: count, by: 24) {
      let end = min(count, start + 24)
      let base = packets[start].mStartOffset
      guard base >= 0, base < size, buffers.count < 16384 else { throw AudioFailure.invalidAudio }
      var descriptions = [AudioStreamPacketDescription]()
      descriptions.reserveCapacity(end - start)
      var last = Int(base)
      var samples = 0
      for index in start..<end {
        var packet = packets[index]
        guard packet.mStartOffset == last, packet.mDataByteSize > 0,
          packet.mDataByteSize <= size - last, packet.mVariableFramesInPacket <= 4096
        else { throw AudioFailure.invalidAudio }
        packet.mStartOffset -= base
        last += Int(packet.mDataByteSize)
        samples +=
          packet.mVariableFramesInPacket == 0
          ? framesPerPacket : Int(packet.mVariableFramesInPacket)
        descriptions.append(packet)
      }
      let length = last - Int(base)
      var block: CMBlockBuffer?
      guard
        CMBlockBufferCreateWithMemoryBlock(
          allocator: nil, memoryBlock: nil, blockLength: length,
          blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: length,
          flags: 0,
          blockBufferOut: &block) == noErr, let block,
        CMBlockBufferReplaceDataBytes(
          with: bytes.advanced(by: Int(base)), blockBuffer: block, offsetIntoDestination: 0,
          dataLength: length) == noErr
      else { throw AudioFailure.invalidAudio }
      var sample: CMSampleBuffer?
      let status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
        allocator: nil, dataBuffer: block,
        formatDescription: format, sampleCount: end - start,
        presentationTimeStamp: CMTime(value: frames, timescale: rate),
        packetDescriptions: descriptions, sampleBufferOut: &sample)
      guard status == noErr, let sample else { throw AudioFailure.invalidAudio }
      buffers.append(sample)
      frames += Int64(samples)
    }
  }
}

extension AudioPackets {
  func index(at seconds: Double) -> Int {
    var low = 0
    var high = buffers.count
    while low < high {
      let middle = low + (high - low) / 2
      if buffers[middle].presentationTimeStamp.seconds <= seconds {
        low = middle + 1
      } else {
        high = middle
      }
    }
    return max(0, low - 1)
  }
}
