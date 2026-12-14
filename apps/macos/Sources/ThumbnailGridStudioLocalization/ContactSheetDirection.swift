import AppKit

public struct ContactSheetDirection {
    public let isRightToLeft: Bool

    public init(isRightToLeft: Bool) {
        self.isRightToLeft = isRightToLeft
    }

    public func textStyle() -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.alignment = isRightToLeft ? .right : .left
        style.baseWritingDirection = isRightToLeft ? .rightToLeft : .leftToRight
        style.lineBreakMode = .byTruncatingTail
        return style
    }

    public func position(_ rect: CGRect, in bounds: CGRect) -> CGRect {
        guard isRightToLeft else { return rect }
        return CGRect(x: bounds.minX + bounds.maxX - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
    }

    public func fittedText(_ line: NSAttributedString, width: CGFloat) -> NSAttributedString {
        let lineWidth = ceil(line.size().width)
        guard width > 0, lineWidth > width, line.length > 0,
              let font = line.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else { return line }
        let fitted = NSMutableAttributedString(attributedString: line)
        // Fallback glyphs can occupy more space after the font is resized.
        let fontSize = max(min(9, font.pointSize), font.pointSize * width / lineWidth * 0.9)
        guard let resizedFont = NSFont(descriptor: font.fontDescriptor, size: fontSize) else { return line }
        fitted.addAttribute(.font, value: resizedFont, range: NSRange(location: 0, length: fitted.length))
        return fitted
    }
}
