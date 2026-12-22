/// A group of figures the user can turn off. What is off is not recorded, and is not read either
/// unless another module needs it.
public enum Module: String, CaseIterable, Sendable {
    case power, memory, cpu, gpu, network, temperature
}

extension Set<Module> {
    public static var all: Self { Set(Module.allCases) }

    /// GPU energy is only known for the whole Mac, so power needs the GPU time of each app.
    var needsGPUTime: Bool { contains(.gpu) || contains(.power) }
}
