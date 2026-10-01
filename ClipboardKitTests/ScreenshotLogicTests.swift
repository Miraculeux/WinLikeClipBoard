import AppKit
import CoreMedia
import XCTest
@testable import ClipboardKit

final class ScreenshotLogicTests: XCTestCase {
    func testSourceRectConvertsBottomLeftSelectionToDisplayLocalTopLeft() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let selection = CGRect(x: 100, y: 200, width: 300, height: 150)

        XCTAssertEqual(CaptureGeometry.sourceRect(selection: selection, screenFrame: screen),
                       CGRect(x: 100, y: 550, width: 300, height: 150))
        XCTAssertEqual(CaptureGeometry.sourceRect(selection: screen, screenFrame: screen),
                       CGRect(x: 0, y: 0, width: 1440, height: 900))
    }

    func testSourceRectHandlesDisplaysLeftOfAndAbovePrimary() {
        let screens = [
            CGRect(x: -1280, y: -200, width: 1280, height: 800),
            CGRect(x: 200, y: 900, width: 1280, height: 800)
        ]
        for screen in screens {
            let selection = CGRect(x: screen.minX + 25, y: screen.minY + 50,
                                   width: 100, height: 200)
            XCTAssertEqual(CaptureGeometry.sourceRect(selection: selection, screenFrame: screen),
                           CGRect(x: 25, y: 550, width: 100, height: 200))
        }
    }

    func testCropRectRoundsRetinaPixelsAndClipsToFrozenImage() {
        let screen = CGRect(x: -100, y: 200, width: 100, height: 80)
        let selection = CGRect(x: -99.7, y: 260.2, width: 20.4, height: 10.2)
        XCTAssertEqual(CaptureGeometry.cropRect(selection: selection, screenFrame: screen,
                                                scale: 2, imageSize: CGSize(width: 200, height: 160)),
                       CGRect(x: 1, y: 19, width: 41, height: 20))

        let overhanging = CGRect(x: -105, y: 260, width: 20, height: 30)
        XCTAssertEqual(CaptureGeometry.cropRect(selection: overhanging, screenFrame: screen,
                                                scale: 2, imageSize: CGSize(width: 200, height: 160)),
                       CGRect(x: 0, y: 0, width: 30, height: 40))
    }

    func testCropRectOutsideFrozenImageIsNullAndTinySelectionRoundsToZero() {
        let screen = CGRect(x: 0, y: 0, width: 100, height: 80)
        let outside = CaptureGeometry.cropRect(
            selection: CGRect(x: 150, y: 10, width: 10, height: 10),
            screenFrame: screen, scale: 1, imageSize: screen.size
        )
        XCTAssertTrue(outside.isNull)
        let tiny = CaptureGeometry.cropRect(
            selection: CGRect(x: 10, y: 10, width: 0.2, height: 0.2),
            screenFrame: screen, scale: 2, imageSize: CGSize(width: 200, height: 160)
        )
        XCTAssertEqual(tiny.width, 0)
        XCTAssertEqual(tiny.height, 0)
    }

    func testGlobalWindowRectConvertsToOverlayOnOffsetDisplay() {
        XCTAssertEqual(
            CaptureGeometry.viewRect(
                fromCG: CGRect(x: -1200, y: 400, width: 200, height: 100),
                screenFrame: CGRect(x: -1280, y: -200, width: 1280, height: 800),
                primaryHeight: 900
            ),
            CGRect(x: 80, y: 600, width: 200, height: 100)
        )
        XCTAssertEqual(
            CaptureGeometry.viewRect(
                fromCG: CGRect(x: 250, y: -300, width: 100, height: 200),
                screenFrame: CGRect(x: 200, y: 900, width: 1280, height: 800),
                primaryHeight: 900
            ),
            CGRect(x: 50, y: 100, width: 100, height: 200)
        )
    }

    func testRecordingDimensionsTruncateToEvenPixelsWithMinimumOfTwo() {
        let retina = ScreenRecorder.encodingDimensions(size: CGSize(width: 100.9, height: 51.9), scale: 2)
        XCTAssertEqual(retina.width, 200)
        XCTAssertEqual(retina.height, 102)
        let odd = ScreenRecorder.encodingDimensions(size: CGSize(width: 101, height: 53), scale: 1)
        XCTAssertEqual(odd.width, 100)
        XCTAssertEqual(odd.height, 52)
        let tiny = ScreenRecorder.encodingDimensions(size: CGSize(width: 0.4, height: 1), scale: 1)
        XCTAssertEqual(tiny.width, 2)
        XCTAssertEqual(tiny.height, 2)
    }

    func testGIFSamplingAcceptsFirstFrameAndExactIntervalOnly() {
        let start = CMTime(value: 6_000, timescale: 600)
        XCTAssertTrue(ScreenRecorder.shouldSampleGIF(at: start, lastTime: nil, targetFPS: 12))
        XCTAssertFalse(ScreenRecorder.shouldSampleGIF(at: start, lastTime: start, targetFPS: 12))
        XCTAssertFalse(ScreenRecorder.shouldSampleGIF(
            at: CMTime(value: 6_049, timescale: 600), lastTime: start, targetFPS: 12
        ))
        XCTAssertTrue(ScreenRecorder.shouldSampleGIF(
            at: CMTime(value: 6_050, timescale: 600), lastTime: start, targetFPS: 12
        ))
        XCTAssertFalse(ScreenRecorder.shouldSampleGIF(
            at: CMTime(value: 5_999, timescale: 600), lastTime: start, targetFPS: 12
        ))
        XCTAssertTrue(ScreenRecorder.shouldSampleGIF(
            at: CMTime(value: 6_200, timescale: 600), lastTime: start, targetFPS: 12
        ))
    }

    func testGIFDownsamplePreservesImagesAtOrBelowShortSideLimit() throws {
        for size in [(20, 10), (20, 12)] {
            let image = try makeImage(width: size.0, height: size.1)
            let output = try XCTUnwrap(ScreenRecorder.downsample(image, maxShortSide: 12))
            XCTAssertTrue(output === image)
        }
    }

    func testGIFDownsamplePreservesAspectRatioInBothOrientations() throws {
        for size in [(40, 20), (20, 40)] {
            let image = try makeImage(width: size.0, height: size.1, constant: 80)
            let output = try XCTUnwrap(ScreenRecorder.downsample(image, maxShortSide: 10))
            XCTAssertEqual(output.width, size.0 / 2)
            XCTAssertEqual(output.height, size.1 / 2)
            XCTAssertEqual(output.bitsPerComponent, 8)
            let bytes = try pixelBytes(output)
            XCTAssertEqual(bytes[0], 80)
            XCTAssertEqual(bytes[3], 255)
        }
    }

    func testEmptyStitcherHasNoFinalImage() {
        let stitcher = VerticalStitcher()
        XCTAssertEqual(stitcher.width, 0)
        XCTAssertEqual(stitcher.height, 0)
        XCTAssertEqual(stitcher.frameCount, 0)
        XCTAssertNil(stitcher.finalize())
    }

    func testFirstStitchedFramePreservesPixelDimensionsAndRows() throws {
        let stitcher = VerticalStitcher()
        let frame = try makeImage(width: 17, height: 48)
        guard case .firstFrame(rows: 48) = stitcher.add(frame: frame) else {
            return XCTFail("Expected the initial frame to seed the canvas")
        }
        XCTAssertEqual(stitcher.width, 17)
        XCTAssertEqual(stitcher.height, 48)
        XCTAssertEqual(stitcher.frameCount, 1)
        XCTAssertEqual(try pixelBytes(XCTUnwrap(stitcher.finalize())), try pixelBytes(frame))
    }

    func testScrollingAppendsOnlyNewRowsAcrossMultipleFrames() throws {
        // Exercise both upsampling and downsampling into the 64-column matcher.
        for width in [17, 96] {
            let stitcher = VerticalStitcher()
            _ = stitcher.add(frame: try makeImage(width: width, height: 48))
            for offset in [16, 32] {
                let result = stitcher.add(frame: try makeImage(width: width, height: 48, rowOffset: offset))
                guard case .appended(let rows, let error) = result else {
                    XCTFail("Expected a matching overlap at offset \(offset)")
                    continue
                }
                XCTAssertEqual(rows, 16)
                XCTAssertEqual(error, 0)
            }
            XCTAssertEqual(stitcher.height, 80)
            XCTAssertEqual(stitcher.frameCount, 3)
            let output = try XCTUnwrap(stitcher.finalize())
            XCTAssertEqual(output.width, width)
            XCTAssertEqual(output.height, 80)
            XCTAssertEqual(try pixelBytes(output), try pixelBytes(makeImage(width: width, height: 80)))
        }
    }

    func testDuplicateFrameDoesNotGrowCanvas() throws {
        let stitcher = VerticalStitcher()
        let frame = try makeImage(width: 17, height: 48)
        _ = stitcher.add(frame: frame)
        guard case .duplicate = stitcher.add(frame: frame) else {
            return XCTFail("Expected identical frame to be skipped")
        }
        XCTAssertEqual(stitcher.height, 48)
        XCTAssertEqual(stitcher.frameCount, 2)
        XCTAssertEqual(try pixelBytes(XCTUnwrap(stitcher.finalize())), try pixelBytes(frame))
    }

    func testWidthMismatchLeavesCanvasIntactAndNextValidFrameStillAppends() throws {
        let stitcher = VerticalStitcher()
        let first = try makeImage(width: 17, height: 48)
        _ = stitcher.add(frame: first)
        guard case .widthMismatch = stitcher.add(frame: try makeImage(width: 18, height: 48)) else {
            return XCTFail("Expected changed width to be rejected")
        }
        XCTAssertEqual(stitcher.width, 17)
        XCTAssertEqual(stitcher.height, 48)
        XCTAssertEqual(try pixelBytes(XCTUnwrap(stitcher.finalize())), try pixelBytes(first))
        guard case .appended(rows: 16, perPixel: 0) =
                stitcher.add(frame: try makeImage(width: 17, height: 48, rowOffset: 16)) else {
            return XCTFail("Expected scratch buffers to recover after a width mismatch")
        }
        XCTAssertEqual(stitcher.height, 64)
        XCTAssertEqual(stitcher.frameCount, 3)
    }

    func testUnrelatedFrameIsRejectedWithoutChangingCanvas() throws {
        let stitcher = VerticalStitcher()
        let black = try makeImage(width: 17, height: 48, constant: 0)
        _ = stitcher.add(frame: black)
        guard case .lowConfidence(let error, let bestS) =
                stitcher.add(frame: try makeImage(width: 17, height: 48, constant: 255)) else {
            return XCTFail("Expected unrelated content to fail confidence threshold")
        }
        XCTAssertEqual(error, 65_025)
        XCTAssertEqual(bestS, 0)
        XCTAssertEqual(stitcher.height, 48)
        XCTAssertEqual(stitcher.frameCount, 2)
        XCTAssertEqual(try pixelBytes(XCTUnwrap(stitcher.finalize())), try pixelBytes(black))
    }

    func testShortFrameCannotSupplyMatchingStrip() throws {
        let stitcher = VerticalStitcher()
        _ = stitcher.add(frame: try makeImage(width: 17, height: 7))
        guard case .duplicate = stitcher.add(frame: try makeImage(width: 17, height: 7, rowOffset: 2)) else {
            return XCTFail("Expected frames shorter than the minimum strip to be skipped")
        }
        XCTAssertEqual(stitcher.height, 7)
    }

    func testChangedFrameHeightReusesCanvasAndAppendsCorrectRows() throws {
        let stitcher = VerticalStitcher()
        _ = stitcher.add(frame: try makeImage(width: 17, height: 48))
        guard case .appended(rows: 16, perPixel: 0) =
                stitcher.add(frame: try makeImage(width: 17, height: 32, rowOffset: 32)) else {
            return XCTFail("Expected matching rows despite changed frame height")
        }
        XCTAssertEqual(stitcher.height, 64)
        XCTAssertEqual(try pixelBytes(XCTUnwrap(stitcher.finalize())),
                       try pixelBytes(makeImage(width: 17, height: 64)))
    }

    func testScreenshotOutputURLUsesDeterministicTimestampAndPNGExtension() throws {
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let url = CaptureOutput.destinationURL(folder: "/fixtures/captures",
                                               date: Date(timeIntervalSince1970: 0), timeZone: utc)
        XCTAssertTrue(url.isFileURL)
        XCTAssertEqual(url.deletingLastPathComponent().path, "/fixtures/captures")
        XCTAssertEqual(url.lastPathComponent, "Screenshot 1970-01-01 at 00.00.00.png")
        XCTAssertEqual(url.pathExtension, "png")
    }

    func testScreenshotOutputURLHonorsTimeZoneAndFoldersWithSpaces() throws {
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 19_800))
        let url = CaptureOutput.destinationURL(folder: "/fixtures/capture folder",
                                               date: Date(timeIntervalSince1970: 0), timeZone: zone)
        XCTAssertEqual(url.deletingLastPathComponent().path, "/fixtures/capture folder")
        XCTAssertEqual(url.lastPathComponent, "Screenshot 1970-01-01 at 05.30.00.png")
    }

    /// Opaque grayscale stripes with a non-repeating sequence over the tested
    /// row range make overlap positions unambiguous without screen capture.
    private func makeImage(width: Int, height: Int, rowOffset: Int = 0, constant: UInt8? = nil) throws -> CGImage {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(width * height * 4)
        for row in 0..<height {
            let value = constant ?? UInt8(((row + rowOffset) * 73 + 19) % 256)
            for _ in 0..<width {
                bytes.append(contentsOf: [value, value, value, 255])
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        return try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
    }

    private func pixelBytes(_ image: CGImage) throws -> Data {
        let provider = try XCTUnwrap(image.dataProvider)
        return try XCTUnwrap(provider.data) as Data
    }
}
