import Foundation

struct AdminSnapshot {
  let payload: JSON
  var settings: JSON { payload.obj("settings") }
  var extensions: JSON { payload.obj("extensions") }
  var grants: [String: [String]] { payload.obj("permissions").compactMapValues { entry in
    (entry as? [Any])?.compactMap { value in
      if let name = value as? String { return name }
      if let number = value as? Int { return String(number) }
      return nil
    }
  } }
  var enabled: Set<String> {
    Set((try? JSONDecoder().decode([String].self, from: Data(settings.string("extensions_enabled").utf8))) ?? [])
  }
  init(document: Data) throws {
    let text = String(decoding: document, as: UTF8.self)
    let re = try NSRegularExpression(pattern: #"(?is)<script\s+id="flarum-json-payload"\s+type="application/json"\s*>(.*?)</script\s*>"#)
    guard let entry = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
      let range = Range(entry.range(at: 1), in: text),
      let root = (try? JSONSerialization.jsonObject(with: Data(text[range].utf8))) as? JSON
    else { throw TeaError("无法读取茶馆管理数据，请检查管理员登录状态") }
    let payload = root["payload"] as? JSON ?? root
    guard payload["settings"] is JSON, payload["extensions"] is JSON || payload["extensions"] is [JSON], payload["permissions"] != nil
    else { throw TeaError("管理数据不完整，请重新加载") }
    self.payload = payload
  }
}
