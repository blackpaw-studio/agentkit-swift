import CoreGraphics
import Foundation
import Testing
@testable import AgentKitBuild

@Suite struct AppIconImageTests {
    private typealias RGB = IconFixtures.RGB

    private func decoded(_ data: Data) throws -> CGImage { try #require(IconFixtures.decode(data)) }

    // MARK: normalize

    @Test func aWideImageKeepsItsCentre() throws {
        // Red | green | blue, each a square: only the middle one survives the crop.
        let wide = IconFixtures.stripes([.red, .green, .blue], width: 3_600, height: 1_200)
        let result = try AppIconImage.normalize(wide, host: .appwright)
        let image = try decoded(result.png)

        #expect(image.width == AppIconImage.side && image.height == AppIconImage.side)
        #expect(result.warnings == [.cropped])
        for x in [0.02, 0.5, 0.98] { #expect(IconFixtures.color(in: image, x: x, y: 0.5).isClose(to: .green), "at \(x)") }
    }

    @Test func aSmallImageIsScaledUpWithAWarningNamingItsSize() throws {
        let result = try AppIconImage.normalize(IconFixtures.stripes([.red, .blue], width: 300, height: 200), host: .appwright)
        let image = try decoded(result.png)
        #expect(image.width == AppIconImage.side && image.height == AppIconImage.side)
        #expect(result.warnings == [.cropped, .upscaled(from: 200)])
        #expect(IconFixtures.color(in: image, x: 0.1, y: 0.5).isClose(to: .red))
        #expect(IconFixtures.color(in: image, x: 0.9, y: 0.5).isClose(to: .blue))
    }

    @Test func aSquareImageOfTheRightSizeOrLargerNeedsNoWarning() throws {
        #expect(try AppIconImage.normalize(IconFixtures.stripes([.red], width: 1_024, height: 1_024), host: .appwright).warnings.isEmpty)
        #expect(try AppIconImage.normalize(IconFixtures.stripes([.red], width: 1_500, height: 1_500), host: .appwright).warnings.isEmpty)
    }

    @Test func transparentPixelsBecomeWhiteAndNoAlphaIsStored() throws {
        let image = try decoded(AppIconImage.normalize(IconFixtures.stripes([nil, .blue], width: 1_024, height: 1_024), host: .appwright).png)
        #expect(!IconFixtures.hasAlpha(image))
        #expect(IconFixtures.color(in: image, x: 0.25, y: 0.5) == .white)
        #expect(IconFixtures.color(in: image, x: 0.75, y: 0.5).isClose(to: .blue))
    }

    @Test func aRotatedPhotoComesOutUpright() throws {
        // Orientation 6: the stored image has to be turned 90° clockwise, so its left edge ends up at the top.
        let photo = IconFixtures.stripes([.red, .blue], width: 1_200, height: 1_200, type: .jpeg, orientation: 6)
        let image = try decoded(AppIconImage.normalize(photo, host: .appwright).png)
        #expect(IconFixtures.color(in: image, x: 0.5, y: 0.1).isClose(to: .red))
        #expect(IconFixtures.color(in: image, x: 0.5, y: 0.9).isClose(to: .blue))
    }

    @Test func whatNormalizeWritesIsAValidIconThatFitsItsFile() throws {
        let png = try AppIconImage.normalize(IconFixtures.stripes([.red, nil, .blue], width: 700, height: 400), host: .appwright).png
        _ = try AppIconImage.icon(png, host: .appwright)
        #expect(png.count <= ProjectRootFile.appIcon.maxBytes)
    }

    // MARK: Bad data

    static let unreadable: [Data] = [
        Data(), Data("not an image".utf8), Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
        Data("%PDF-1.4\n%%EOF".utf8), IconFixtures.blackPNG(width: 0, height: 0, isTruncated: true),
        IconFixtures.stripes([.red, .blue], width: 1_024, height: 1_024).prefix(60),
    ]

    @Test(arguments: unreadable)
    func garbageIsRefused(data: Data) {
        #expect(throws: AppIconImageError.unreadable(appName: "Appwright")) { try AppIconImage.normalize(data, host: .appwright) }
        #expect(throws: AppIconImageError.unreadable(appName: "Appwright")) { try AppIconImage.icon(data, host: .appwright) }
    }

    @Test func hugeDimensionsAreRefusedFromTheHeaderAlone() {
        // A few kilobytes that would decode to more than 300 MB.
        let bomb = IconFixtures.blackPNG(width: 9_000, height: 9_000)
        #expect(bomb.count < 20_000)
        #expect(throws: AppIconImageError.tooLarge) { try AppIconImage.normalize(bomb, host: .appwright) }
        #expect(throws: AppIconImageError.tooLarge) { try AppIconImage.icon(bomb, host: .appwright) }
        #expect(throws: AppIconImageError.tooLarge) { try AppIconImage.thumbnail(bomb, maxPixels: 120, host: .appwright) }
    }

    @Test func aCompactImageWithinTheLimitIsAccepted() throws {
        _ = try AppIconImage.icon(IconFixtures.blackPNG(width: 2_048, height: 2_048), host: .appwright)
    }

    @Test func aPhoneCameraPhotoIsNotTooLarge() {
        #expect(AppIconImage.Limit.picked.allows(width: 8_064, height: 6_048))
        #expect(!AppIconImage.Limit.picked.allows(width: 100_000, height: 100_000))
        #expect(!AppIconImage.Limit.picked.allows(width: .max, height: .max))
        #expect(!AppIconImage.Limit.picked.allows(width: 1, height: 1_000_000))
    }

    // MARK: Limits

    @Test func aStoredIconHasALowerLimitThanAPickedPicture() throws {
        let side = AppIconImage.Limit.stored.maxDimension
        let (atLimit, over) = (IconFixtures.blackPNG(width: side, height: side), IconFixtures.blackPNG(width: side + 1, height: side + 1))
        _ = try AppIconImage.icon(atLimit, host: .appwright)
        #expect(throws: AppIconImageError.tooLarge) { try AppIconImage.icon(over, host: .appwright) }

        _ = try AppIconImage.normalize(over, host: .appwright)
        _ = try AppIconImage.normalize(atLimit, host: .appwright, limit: .stored)
        #expect(throws: AppIconImageError.tooLarge) { try AppIconImage.normalize(over, host: .appwright, limit: .stored) }
    }

    @Test func anInterlacedPNGGetsTheLowerLimitEvenWhenPicked() throws {
        // ImageIO holds every pixel of one while it decodes, however small the result.
        let side = AppIconImage.Limit.stored.maxDimension
        _ = try AppIconImage.normalize(IconFixtures.blackPNG(width: side, height: side, isInterlaced: true), host: .appwright)
        let over = IconFixtures.blackPNG(width: side + 1, height: side + 1, isInterlaced: true)
        #expect(throws: AppIconImageError.tooLarge) { try AppIconImage.normalize(over, host: .appwright) }
        #expect(throws: AppIconImageError.tooLarge) { try AppIconImage.thumbnail(over, maxPixels: 120, host: .appwright) }
    }

    // MARK: icon, resized

    @Test func aNonSquareFileIsNotAnIcon() {
        let wide = IconFixtures.stripes([.red], width: 200, height: 100)
        #expect(throws: AppIconImageError.notSquare(width: 200, height: 100)) { try AppIconImage.icon(wide, host: .appwright) }
    }

    @Test func aSquareJPEGNamedPNGIsFine() throws {
        _ = try AppIconImage.icon(IconFixtures.stripes([.red], width: 256, height: 256, type: .jpeg), host: .appwright)
    }

    @Test(arguments: ExportIcon.files.map(\.pixels))
    func resizedIsAnOpaquePNGOfTheExactSize(pixels: Int) throws {
        let icon = try AppIconImage.icon(IconFixtures.stripes([nil, .green], width: 1_024, height: 1_024), host: .appwright)
        let data = try AppIconImage.png(icon, pixels: pixels, host: .appwright)
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        let image = try decoded(data)
        #expect(image.width == pixels && image.height == pixels)
        #expect(!IconFixtures.hasAlpha(image))
        #expect(IconFixtures.color(in: image, x: 0.25, y: 0.5) == .white)
        #expect(IconFixtures.color(in: image, x: 0.75, y: 0.5).isClose(to: .green))
    }

    @Test func aThumbnailKeepsTheWholeImageAndItsShape() throws {
        let image = try AppIconImage.thumbnail(IconFixtures.stripes([.red, .blue], width: 1_200, height: 600), maxPixels: 300, host: .appwright)
        #expect(max(image.width, image.height) <= 300)
        #expect(image.width == image.height * 2)
        #expect(IconFixtures.color(in: image, x: 0.1, y: 0.5).isClose(to: .red))
    }
}
