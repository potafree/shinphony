import CoreImage
import Foundation
#if canImport(Vision)
import Vision
#endif

/// Reads a QR code out of a picked image (`VNDetectBarcodesRequest`, QR only).
/// Returns the first decoded payload, or nil when the image holds no readable code.
public enum BarcodeImageReader {
    public static func detectQR(in image: CGImage) -> String? {
        #if canImport(Vision)
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([request])) != nil else { return nil }
        for observation in request.results ?? [] {
            if let payload = observation.payloadStringValue, !payload.isEmpty {
                return payload
            }
        }
        return nil
        #else
        return nil
        #endif
    }
}
