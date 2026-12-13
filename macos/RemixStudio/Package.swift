// swift-tools-version: 6.2
import PackageDescription

// Otimiza o C++ também no debug: Eigen, Rubber Band e as portas do librosa ficam inviáveis em -O0.
// -ffp-contract=off evita FMA implícito, para os arredondamentos baterem com os do NumPy.
let cxxMotor: [CXXSetting] = [
    .headerSearchPath("."),  // `#include "comum/..."`, `"ponte/..."`, `"terceiros/..."`
    .headerSearchPath("../../Vendor/demucs.cpp-4edae49/vendor/eigen"),  // o Eigen que o CDemucs vendoriza, para o código do motor
    .define("EIGEN_USE_BLAS"), .define("NDEBUG"),
    .unsafeFlags(["-O2", "-ffp-contract=off", "-Wno-deprecated-enum-enum-conversion", "-Wno-enum-enum-conversion"]),  // o aviso vem dos cabeçalhos do Eigen
]

let package = Package(
    name: "RemixStudio",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "RemixCore", targets: ["RemixCore"]),
        .executable(name: "RemixStudio", targets: ["RemixStudio"]),
    ],
    dependencies: [
        .package(url: "https://github.com/x-sheep/swift-property-based.git", exact: "2.1.0"),
        // Feature da Letra: Whisper on-device via CoreML (muito melhor que o SpeechTranscriber da Apple em voz cantada). v0.13.1 é a última
        // versão leve do WhisperKit (depende só de swift-transformers); da v0.15 em diante ela puxa Vapor e OpenAPI, peso que não queremos.
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", exact: "0.13.1"),
    ],
    targets: [
        .target(
            name: "CSoxr", path: "Vendor/soxr-a66f3ee",
            sources: [  // a lista do src/CMakeLists.txt para arm64: cr32, cr32s, cr64 e vr32, PFFFT, sem as ligações libsamplerate
                "src/soxr.c", "src/data-io.c", "src/dbesi0.c", "src/filter.c", "src/fft4g64.c", "src/cr.c",
                "src/cr32.c", "src/fft4g32.c", "src/cr64.c", "src/vr32.c",
                "src/cr32s.c", "src/pffft32s.c", "src/util32s.c",
            ],
            publicHeadersPath: "include",  // soxr-config.h escrito à mão e o atalho soxr.h
            cSettings: [.define("SOXR_LIB"), .headerSearchPath("src"), .unsafeFlags(["-O2", "-w"])]),
        .target(
            name: "CDemucs", path: "Vendor/demucs.cpp-4edae49",
            sources: ["src"], publicHeadersPath: "src",
            cxxSettings: [.headerSearchPath("vendor/eigen"), .define("EIGEN_USE_BLAS"), .define("NDEBUG"),
                          .unsafeFlags(["-O3", "-w"])],
            linkerSettings: [.linkedFramework("Accelerate")]),
        .target(
            name: "CRubberBand", path: "Vendor/rubberband-3.3.0",
            sources: ["single/RubberBandSingle.cpp"], publicHeadersPath: "rubberband",
            cxxSettings: [  // as mesmas defines que o setup.py do pedalboard 0.9.26 usa no macOS
                .define("ALREADY_CONFIGURED"), .define("USE_BQRESAMPLER", to: "1"), .define("NO_THREADING"),
                .define("HAVE_VDSP", to: "1"), .define("MACOS", to: "1"), .define("NOMINMAX"),
                // NDEBUG vem dos CFLAGS do Python no build do pedalboard e desliga o Profiler do Rubber Band (NO_TIMING), que
                // grava em mapas estáticos sem mutex quando há NO_THREADING: sem ele, esticar em paralelo é corrida de dados.
                .define("NDEBUG"),
                .unsafeFlags(["-O2", "-w"]),  // -w: avisos de código de terceiros não são nossos
            ],
            linkerSettings: [.linkedFramework("Accelerate")]),
        .target(
            name: "RemixMotor",
            dependencies: ["CRubberBand", "CSoxr", "CDemucs"],
            cxxSettings: cxxMotor,
            linkerSettings: [.linkedFramework("Accelerate")]),
        .target(
            name: "RemixCore",
            dependencies: ["RemixMotor", .product(name: "WhisperKit", package: "WhisperKit")],
            resources: [.copy("Recursos/Prompts"), .copy("Recursos/Skills")],
            linkerSettings: [.linkedFramework("Accelerate"), .linkedLibrary("sqlite3")]),
        .executableTarget(
            name: "RemixStudio",
            dependencies: ["RemixCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(
            name: "RemixMotorTests",
            dependencies: ["RemixCore", "RemixMotor", .product(name: "PropertyBased", package: "swift-property-based")]),
        .testTarget(
            name: "RemixCoreTests",
            dependencies: ["RemixCore", .product(name: "PropertyBased", package: "swift-property-based")]),
    ],
    swiftLanguageModes: [.v6],
    cLanguageStandard: .gnu11,
    cxxLanguageStandard: .cxx20
)
