@_exported import SDAccelerate

public let vDSP_HANN_DENORM = 0, vDSP_HALF_WINDOW = 1, vDSP_HANN_NORM = 2
public let FFT_FORWARD = 1, FFT_INVERSE = -1, kFFTRadix2 = 0

public enum vDSP {
    public enum WindowSequence: Sendable { case hanningNormalized, hanningDenormalized }
    public static func window(ofType: Float.Type, usingSequence sequence: WindowSequence, count: Int, isHalfWindow: Bool) -> [Float] {
        var window = [Float](repeating: 0, count: count)
        vDSP_hann_window(&window, vDSP_Length(count), Int32((sequence == .hanningNormalized ? vDSP_HANN_NORM : 0) | (isHalfWindow ? vDSP_HALF_WINDOW : 0)))
        return window
    }
}
