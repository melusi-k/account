import Foundation
import PDFKit
import Testing
import UIKit
import Vision
@testable import Account

/// Stage 0 feasibility spike only. Fixtures are generated in memory and contain no bank or
/// personal data. These tests prove framework availability and basic extraction behaviour;
/// they do not implement statement parsing or create transaction records.
@MainActor
struct StatementPDFFeasibilityTests {
    private let pageBounds = CGRect(x: 0, y: 0, width: 612, height: 792)

    private func makeTextPDF(pages: [String], rotateFirstPage: Bool = false) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: pageBounds)
        return renderer.pdfData { context in
            for (index, text) in pages.enumerated() {
                context.beginPage()
                if index == 0, rotateFirstPage {
                    context.cgContext.translateBy(x: pageBounds.width, y: 0)
                    context.cgContext.rotate(by: .pi / 2)
                }
                (text as NSString).draw(
                    at: CGPoint(x: 48, y: 96),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 22)]
                )
            }
        }
    }

    private func makeScannedPDF(text: String) -> Data {
        let imageSize = CGSize(width: 1240, height: 1754)
        let image = UIGraphicsImageRenderer(size: imageSize).image { rendererContext in
            UIColor.white.setFill()
            rendererContext.fill(CGRect(origin: .zero, size: imageSize))
            (text as NSString).draw(
                at: CGPoint(x: 100, y: 420),
                withAttributes: [
                    .font: UIFont.boldSystemFont(ofSize: 72),
                    .foregroundColor: UIColor.black
                ]
            )
        }

        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: imageSize))
        return renderer.pdfData { context in
            context.beginPage()
            image.draw(in: CGRect(origin: .zero, size: imageSize))
        }
    }

    @Test func pdfKitExtractsTextFromSyntheticTextPDF() throws {
        let data = makeTextPDF(pages: ["SYNTHETIC STATEMENT REF QZ4817"])
        let document = try #require(PDFDocument(data: data))
        let page = try #require(document.page(at: 0))

        #expect(document.pageCount == 1)
        #expect(page.string?.contains("SYNTHETIC STATEMENT REF QZ4817") == true)
    }

    @Test func pdfKitPreservesPageBoundariesForSyntheticMultiPagePDF() throws {
        let data = makeTextPDF(pages: ["SYNTHETIC PAGE ONE", "SYNTHETIC PAGE TWO"])
        let document = try #require(PDFDocument(data: data))

        #expect(document.pageCount == 2)
        #expect(document.page(at: 0)?.string?.contains("SYNTHETIC PAGE ONE") == true)
        #expect(document.page(at: 1)?.string?.contains("SYNTHETIC PAGE TWO") == true)
    }

    @Test func visionRecognisesTextInSyntheticImageOnlyPDF() throws {
        let data = makeScannedPDF(text: "SYNTHETIC STATEMENT REF QZ4817")
        let document = try #require(PDFDocument(data: data))
        let page = try #require(document.page(at: 0))
        let image = page.thumbnail(of: CGSize(width: 1240, height: 1754), for: .mediaBox)
        let cgImage = try #require(image.cgImage)

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])

        let observations = request.results ?? []
        let candidates = observations.compactMap { $0.topCandidates(1).first }
        let recognisedText = candidates.map(\.string).joined(separator: " ")

        #expect(!observations.isEmpty)
        #expect(recognisedText.localizedCaseInsensitiveContains("QZ4817"))
        #expect(candidates.allSatisfy { $0.confidence > 0 })
        #expect(observations.allSatisfy {
            $0.boundingBox.width > 0 && $0.boundingBox.height > 0
        })
        // The test proves that Vision returns confidence and normalized page-region geometry.
        // Production page/region locators and low-confidence review thresholds remain unimplemented.
    }

    @Test func malformedPDFIsRejectedWithoutAttemptingOCR() {
        let document = PDFDocument(data: Data("not a PDF".utf8))
        #expect(document == nil)
    }

    @Test func rotatedPageRemainsReadableByPDFKit() throws {
        let data = makeTextPDF(pages: ["SYNTHETIC ROTATED PAGE"], rotateFirstPage: true)
        let document = try #require(PDFDocument(data: data))

        #expect(document.pageCount == 1)
        // PDFKit can open the rotated page. Text orientation/rendering and OCR accuracy still
        // need a separate rotated-image fixture and explicit device evidence.
        #expect(document.page(at: 0) != nil)
    }
}
