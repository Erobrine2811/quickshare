import CoreMedia
import Foundation

/// One encoded HEVC frame. Keyframes also carry the parameter sets the viewer needs to start decoding.
struct VideoPacket: Equatable {
    /// CGImagePropertyOrientation raw value. iPhones always send portrait buffers plus this.
    var orientation: UInt8
    var parameterSets: [Data]
    var frame: Data

    var isKeyframe: Bool { !parameterSets.isEmpty }

    var serialized: Data {
        var data = Data(capacity: frame.count + 256)
        data.append(orientation)
        data.append(UInt8(parameterSets.count))
        for set in parameterSets {
            data.append(bigEndian: UInt32(set.count))
            data.append(set)
        }
        data.append(frame)
        return data
    }

    init(orientation: UInt8, parameterSets: [Data], frame: Data) {
        self.orientation = orientation
        self.parameterSets = parameterSets
        self.frame = frame
    }

    init?(_ data: Data) {
        guard data.count > 2 else { return nil }
        var rest = data.dropFirst(2)
        orientation = data[data.startIndex]
        parameterSets = []
        for _ in 0..<data[data.startIndex + 1] {
            guard rest.count >= 4 else { return nil }
            let length = Int(rest.bigEndianUInt32)
            rest = rest.dropFirst(4)
            guard length > 0, rest.count >= length else { return nil }
            parameterSets.append(Data(rest.prefix(length)))
            rest = rest.dropFirst(length)
        }
        guard !rest.isEmpty else { return nil }
        frame = Data(rest)
    }

    init?(_ sample: CMSampleBuffer, orientation: UInt8) {
        guard let block = sample.dataBuffer, let format = sample.formatDescription else { return nil }
        self.orientation = orientation
        parameterSets = []
        let isDependent = sample.sampleAttachments.first?[.notSync] as? Bool ?? false
        if !isDependent { parameterSets = format.parameterSets.map { Data($0) } }
        guard let frame = try? block.dataBytes() else { return nil }
        self.frame = frame
    }

    /// Nil unless this is a keyframe with valid parameter sets.
    var formatDescription: CMFormatDescription? {
        guard isKeyframe else { return nil }
        return try? CMFormatDescription(hevcParameterSets: parameterSets)
    }

    /// A sample the display layer shows as soon as it arrives.
    func sampleBuffer(format: CMFormatDescription) -> CMSampleBuffer? {
        guard let block = try? CMBlockBuffer(length: frame.count),
              (try? frame.withUnsafeBytes({ try block.replaceDataBytes(with: $0) })) != nil,
              let sample = try? CMSampleBuffer(
                dataBuffer: block, formatDescription: format, numSamples: 1,
                sampleTimings: [CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)],
                sampleSizes: [frame.count])
        else { return nil }
        sample.sampleAttachments[0][.displayImmediately] = true
        sample.sampleAttachments[0][.notSync] = !isKeyframe
        return sample
    }
}
