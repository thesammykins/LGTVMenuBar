import Foundation

private let renderingControl = "urn:schemas-upnp-org:service:RenderingControl:1"
private let soap = "http://schemas.xmlsoap.org/soap/envelope/"

/// Targets only the configured room's Master channel, never GroupRenderingControl.
/// https://sonos.svrooij.io/services/rendering-control
struct SonosVolumeClient: SpeakerVolumeClientProtocol {
    private let http: AudioHTTP

    init(host: String, port: Int = 1400) {
        http = AudioHTTP(host: host, port: port)
    }

    func getPlayerStatus() async throws -> (volume: Int, isMuted: Bool) {
        let volume = try await readVolume()
        return (volume, try await readMute())
    }

    private func readVolume() async throws -> Int {
        let value = try await call("GetVolume", output: "CurrentVolume")
        guard value.utf8.allSatisfy({ (48...57).contains($0) }),
              let volume = Int(value), (0...100).contains(volume) else { throw AudioControlError.invalidReply }
        return volume
    }

    private func readMute() async throws -> Bool {
        switch try await call("GetMute", output: "CurrentMute") {
        case "0": false
        case "1": true
        default: throw AudioControlError.invalidReply
        }
    }

    func volumeUp() async throws {
        let volume = try await readVolume()
        if volume < 100 { try await setVolume(volume + 1) }
    }

    func volumeDown() async throws {
        let volume = try await readVolume()
        if volume > 0 { try await setVolume(volume - 1) }
    }

    func setVolume(_ volume: Int) async throws {
        let target = min(max(volume, 0), 100)
        _ = try await call("SetVolume", input: "<DesiredVolume>\(target)</DesiredVolume>")
        guard try await readVolume() == target else { throw AudioControlError.unconfirmed }
    }

    func setMute(_ muted: Bool) async throws {
        _ = try await call("SetMute", input: "<DesiredMute>\(muted ? 1 : 0)</DesiredMute>")
        guard try await readMute() == muted else { throw AudioControlError.unconfirmed }
    }

    private func call(_ action: String, input: String = "", output: String? = nil) async throws -> String {
        var request = try http.request("/MediaRenderer/RenderingControl/Control")
        request.httpMethod = "POST"
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(renderingControl)#\(action)\"", forHTTPHeaderField: "SOAPACTION")
        request.httpBody = Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="\(soap)" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
          <s:Body><u:\(action) xmlns:u="\(renderingControl)">
            <InstanceID>0</InstanceID><Channel>Master</Channel>\(input)
          </u:\(action)></s:Body>
        </s:Envelope>
        """.utf8)
        let data = try await http.send(request)
        return try SonosReply(action: action, output: output).parse(data)
    }
}

/// A single chain of elements, including an empty action response on writes. Reject
/// duplicate values, SOAP faults and unrelated actions even when HTTP reports success.
private final class SonosReply: NSObject, XMLParserDelegate {
    private let expected: [(String, String)]
    private var depth = 0
    private var seen = 0
    private var value = ""

    init(action: String, output: String?) {
        expected = [("Envelope", soap), ("Body", soap), (action + "Response", renderingControl)]
            + (output.map { [($0, "")] } ?? [])
    }

    func parse(_ data: Data) throws -> String {
        guard let text = String(data: data, encoding: .utf8), !text.contains("<!DOCTYPE"),
              !text.utf8.contains(0) else { throw AudioControlError.invalidReply }
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        guard parser.parse(), parser.parserError == nil, depth == 0, seen == expected.count else {
            throw AudioControlError.invalidReply
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        guard depth == seen, seen < expected.count, expected[seen] == (elementName, namespaceURI ?? "") else {
            parser.abortParsing()
            return
        }
        seen += 1
        depth += 1
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        depth -= 1
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if depth == 4 {
            value += string
        } else if !string.allSatisfy(\.isWhitespace) {
            parser.abortParsing()
        }
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        parser.abortParsing()
    }
}
