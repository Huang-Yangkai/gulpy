import Foundation
import CoreImage
import CoreGraphics

enum CartoonizerError: Error {
    case noImage
    case filterFailed
    case cloudEndpointMissing
    case cloudFailed
    case invalidResponse
}

protocol Cartoonizing {
    func cartoonize(_ input: URL, mode: CartoonizerMode) async throws -> URL
    func setCloudEndpoint(_ url: URL?)
}

extension Cartoonizing {
    func setCloudEndpoint(_ url: URL?) {}
}

final class Cartoonizer: Cartoonizing {
    private let session: URLSession
    private var cloudEndpoint: URL?
    private var context: CIContext { .photoWork }

    init(session: URLSession? = nil, cloudEndpoint: URL? = nil) {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        self.session = session ?? URLSession(configuration: config)
        self.cloudEndpoint = cloudEndpoint
    }

    func setCloudEndpoint(_ url: URL?) {
        self.cloudEndpoint = url
    }

    func cartoonize(_ input: URL, mode: CartoonizerMode) async throws -> URL {
        switch mode {
        case .local:
            return try await applyLocalFilters(to: input)
        case .cloud:
            return try await callCloudAPI(input: input)
        case .hybrid:
            if cloudEndpoint != nil {
                do {
                    return try await callCloudAPI(input: input)
                } catch {
                    return try await applyLocalFilters(to: input)
                }
            } else {
                return try await applyLocalFilters(to: input)
            }
        }
    }

    private func applyLocalFilters(to input: URL) async throws -> URL {
        let context = self.context
        return try await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw CartoonizerError.noImage
            }

            let ciImage = CIImage(cgImage: cgImage)
            let filtered = ciImage
                .applyingFilter("CIPhotoEffectTransfer", parameters: [:])
                .applyingFilter("CIEdges", parameters: ["inputIntensity": 0.5])

            let output = input.deletingLastPathComponent()
                .appendingPathComponent("\(UUID().uuidString)_cartoonized.png")
            let colorSpace = cgImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
            try context.writePNGRepresentation(of: filtered, to: output, format: .RGBA8, colorSpace: colorSpace)
            return output
        }.value
    }

    private func callCloudAPI(input: URL) async throws -> URL {
        let session = self.session
        guard let endpoint = cloudEndpoint else {
            throw CartoonizerError.cloudEndpointMissing
        }

        return try await Task.detached(priority: .userInitiated) {
            let data: Data
            do {
                data = try Data(contentsOf: input)
            } catch {
                throw CartoonizerError.noImage
            }

            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("image/png", forHTTPHeaderField: "Content-Type")
            request.httpBody = data

            let (responseData, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
                throw CartoonizerError.cloudFailed
            }

            let output = input.deletingLastPathComponent()
                .appendingPathComponent("\(UUID().uuidString)_cartoonized_cloud.png")
            try responseData.write(to: output)
            return output
        }.value
    }
}
