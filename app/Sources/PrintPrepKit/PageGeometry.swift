import CoreGraphics

public enum PageGeometry {
    public static let a4 = CGSize(width: 595.28, height: 841.89)
    public static let a4Landscape = CGSize(width: 841.89, height: 595.28)
    public static let margin: CGFloat = 36
    public static let textMargin: CGFloat = 54
    public static let maxPixelSize = 2339

    public static func pageSize(forImageWidth width: Int, height: Int) -> CGSize {
        width > height ? a4Landscape : a4
    }

    public static func imageRect(imageWidth: Int, imageHeight: Int, page: CGSize) -> CGRect {
        let available = CGRect(origin: .zero, size: page).insetBy(dx: margin, dy: margin)
        guard imageWidth > 0, imageHeight > 0 else { return available }
        let scale = min(available.width / CGFloat(imageWidth), available.height / CGFloat(imageHeight))
        let size = CGSize(width: CGFloat(imageWidth) * scale, height: CGFloat(imageHeight) * scale)
        return CGRect(x: available.midX - size.width / 2, y: available.midY - size.height / 2,
                      width: size.width, height: size.height)
    }
}
