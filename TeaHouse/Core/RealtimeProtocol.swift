import Foundation

struct RealtimeProtocol {
  static func url(_ attrs: JSON) -> URL? {
    let key = attrs.string("websocket.key")
    let port = Int(attrs.string("websocket.port"))
    guard Client.isSite(Client.forum), attrs.flag("websocket.secure"), !attrs.flag("websocket.disallow_connection"),
      !key.isEmpty, key.count <= 128, key.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil,
      attrs.string("websocket.host").lowercased() == Client.forum.host, port == nil || port == 443 else { return nil }
    var parts = URLComponents()
    parts.scheme = "wss"
    parts.host = Client.forum.host
    parts.path = "/app/" + key
    parts.queryItems = [URLQueryItem(name: "protocol", value: "7"), URLQueryItem(name: "client", value: "swift"), URLQueryItem(name: "version", value: "1.0"), URLQueryItem(name: "flash", value: "false")]
    return parts.url
  }
  static func frame(_ text: String) -> (event: String, channel: String, data: JSON)? {
    guard let body = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? JSON else { return nil }
    let event = body.string("event")
    guard !event.isEmpty else { return nil }
    let data = body["data"] as? JSON ?? ((try? JSONSerialization.jsonObject(with: Data(body.string("data").utf8))) as? JSON ?? [:])
    return (event, body.string("channel"), data)
  }
}
