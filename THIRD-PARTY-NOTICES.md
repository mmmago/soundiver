# Third-party notices

Soundiver is under the [GPL 3.0](LICENSE). It includes or uses the work below, under its own licenses, which are compatible with it. Their full texts are in [THIRD-PARTY-LICENSES.txt](THIRD-PARTY-LICENSES.txt), which comes with the app and its plug-ins.

## In this repository

| | License | Where |
|---|---|---|
| Steinberg's VST 3 interfaces | MIT | [`macOS/Vendor/VST3SDK`](macOS/Vendor/VST3SDK/LICENSE.txt) |
| Apple's AudioUnitSDK | Apache 2.0 | [`macOS/Vendor/AudioUnitSDK`](macOS/Vendor/AudioUnitSDK/LICENSE.txt) |
| Avid's AAX SDK | GPL 3.0, or Avid's commercial license. Used here under the GPL 3.0. | [`macOS/Vendor/AAXSDK`](macOS/Vendor/AAXSDK/LICENSE.txt) |
| [SQLite](https://sqlite.org), for Windows | Public domain | [`Windows/Vendor/SQLite`](Windows/Vendor/SQLite) |
| [dr_libs](https://github.com/mackron/dr_libs) | Public domain or MIT No Attribution | [`Windows/Vendor/dr_libs`](Windows/Vendor/dr_libs) |
| [Signalsmith Stretch and Linear](https://github.com/Signalsmith-Audio/signalsmith-stretch) | MIT | [`Windows/Vendor/Signalsmith`](Windows/Vendor/Signalsmith/LICENSE.txt) |
| [Inter](https://rsms.me/inter/) | SIL Open Font License 1.1 | [`Windows/Vendor/Inter`](Windows/Vendor/Inter/LICENSE.txt) |
| [Silero VAD](https://github.com/snakers4/silero-vad) | MIT | [`Windows/Vendor/Silero`](Windows/Vendor/Silero/LICENSE) |
| [Lucide](https://lucide.dev)'s icons | ISC, some MIT | [`Windows/Vendor/Lucide`](Windows/Vendor/Lucide/LICENSE) |

## Downloaded by the build

All under the Apache License 2.0; their `NOTICE` files name what they include in turn (BoringSSL in swift-nio-ssl and swift-crypto, for example).

- [grpc-swift-2](https://github.com/grpc/grpc-swift-2)
- [grpc-swift-nio-transport](https://github.com/grpc/grpc-swift-nio-transport)
- [swift-algorithms](https://github.com/apple/swift-algorithms)
- [swift-asn1](https://github.com/apple/swift-asn1)
- [swift-async-algorithms](https://github.com/apple/swift-async-algorithms)
- [swift-atomics](https://github.com/apple/swift-atomics)
- [swift-certificates](https://github.com/apple/swift-certificates)
- [swift-collections](https://github.com/apple/swift-collections)
- [swift-crypto](https://github.com/apple/swift-crypto)
- [swift-http-structured-headers](https://github.com/apple/swift-http-structured-headers)
- [swift-http-types](https://github.com/apple/swift-http-types)
- [swift-log](https://github.com/apple/swift-log)
- [swift-nio](https://github.com/apple/swift-nio)
- [swift-nio-extras](https://github.com/apple/swift-nio-extras)
- [swift-nio-http2](https://github.com/apple/swift-nio-http2)
- [swift-nio-ssl](https://github.com/apple/swift-nio-ssl)
- [swift-nio-transport-services](https://github.com/apple/swift-nio-transport-services)
- [swift-numerics](https://github.com/apple/swift-numerics)
- [swift-service-lifecycle](https://github.com/swift-server/swift-service-lifecycle)
- [swift-system](https://github.com/apple/swift-system)

In the Mac app, and beside the one for Windows:

- [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx), Apache License 2.0 ([license](Windows/Vendor/sherpa-onnx/LICENSE))
- [ONNX Runtime](https://github.com/microsoft/onnxruntime), MIT ([license](Windows/Vendor/sherpa-onnx/ONNX-RUNTIME-LICENSE))

With the Windows app:

- [Swift](https://github.com/swiftlang/swift)'s libraries, Foundation included, Apache License 2.0 with its Runtime Library Exception
- [ICU](https://icu.unicode.org), in Foundation, Unicode License V3

## Downloaded by the user

- [Parakeet TDT 0.6b v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3), by NVIDIA, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), converted to ONNX and reduced to 8 bits by the sherpa-onnx project. From Settings → Transcription.

## Not included

Rubber Band, SoX and the DAWs are only opened or talked to when they are on the computer. Nothing of theirs is in Soundiver.
