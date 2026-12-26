/// Four plain values, kept in place: the audio thread never allocates, and `InlineArray` needs macOS 26. For more of them, `SIMD64` is as fast, or a pointer over all of
/// them for a whole loop (`SamplerGrainCloud`): one asked for at each element copies them all, every time.
struct SamplerFour<Element: BitwiseCopyable>: BitwiseCopyable {
    private var first: Element, second: Element, third: Element, fourth: Element

    init(repeating element: Element) { (first, second, third, fourth) = (element, element, element, element) }

    subscript(index: Int) -> Element {
        @inline(__always) get {
            switch index {
            case 0: first
            case 1: second
            case 2: third
            default: fourth
            }
        }
        @inline(__always) set {
            switch index {
            case 0: first = newValue
            case 1: second = newValue
            case 2: third = newValue
            default: fourth = newValue
            }
        }
    }
}
