import Foundation
import CoreGraphics
import ImageIO

/// P4-4: container-metadata pixel probe used to size the adaptive batch window.
///
/// The probe reads only the dimensions stored in the image container. It never
/// decodes pixels, so it is cheap enough to run for every candidate at batch
/// start, and it is deliberately tolerant: an unreadable file or a container
/// without valid dimensions reports `nil` instead of failing the batch.
public extension PhotoLoader {
    /// Returns `width × height` from container metadata, or `nil` when the file
    /// cannot be read or has no usable dimensions.
    ///
    /// Named distinctly from P4-2's preview probe so the two independent PRs
    /// can land in either order without a duplicate-declaration build break.
    static func probeContainerPixelCount(url: URL) -> Int? {
        guard url.isFileURL,
              let source = CGImageSourceCreateWithURL(url.standardizedFileURL as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            return nil
        }
        guard let width = (properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue,
              width > 0, height > 0 else { return nil }
        let (product, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow else { return nil }
        return product
    }
}
