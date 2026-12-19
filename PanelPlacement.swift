import Foundation

enum PanelPlacement {
    static func visibleFrame(_ panel: CGRect, screens: [CGRect]) -> CGRect {
        guard !screens.isEmpty else { return panel }
        let screen = screens.max { lhs, rhs in
            func area(_ rect: CGRect) -> CGFloat {
                let intersection = panel.intersection(rect)
                return intersection.isNull ? 0 : intersection.width * intersection.height
            }
            return area(lhs) < area(rhs)
        }!
        return CGRect(x: max(screen.minX, min(panel.minX, screen.maxX - panel.width)),
                      y: max(screen.minY, min(panel.minY, screen.maxY - panel.height)),
                      width: panel.width, height: panel.height)
    }
}
