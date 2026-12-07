import NotchDesign
import SwiftUI

/// Each tool's brand mark: the shared `BrandMark` (NotchDesign), which the phone draws too.
struct AgentMark: Shape {
    let tool: AgentMonitor.Tool

    func path(in rect: CGRect) -> Path { BrandMark(tool: tool.rawValue).path(in: rect) }

    /// Marks with holes cut by an inner subpath.
    var evenOdd: Bool { BrandMark(tool: tool.rawValue).evenOdd }
}
