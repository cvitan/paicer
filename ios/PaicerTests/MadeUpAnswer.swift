import Foundation

/// Writes an answer the way OpenAI streams it.
enum MadeUpAnswer {
    static func event(_ fields: [String: Any]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: fields, options: .sortedKeys)
        return "event: \(fields["type"]!)\ndata: \(String(decoding: data, as: UTF8.self))\n\n"
    }

    static func message(_ text: String) -> [String: Any] {
        [
            "type": "message", "id": "msg_1", "role": "assistant", "status": "completed",
            "content": [["type": "output_text", "text": text, "annotations": [Any]()]],
        ]
    }

    static func call(_ name: String, _ arguments: [String: Any] = [:], id: String = "call_1")
        -> [String: Any]
    {
        let text = try! JSONSerialization.data(withJSONObject: arguments, options: .sortedKeys)
        return [
            "type": "function_call", "id": "fc_1", "call_id": id, "name": name,
            "namespace": "paicer", "status": "completed",
            "arguments": String(decoding: text, as: UTF8.self),
        ]
    }

    static func writing(_ name: String, _ text: String, id: String = "call_1") -> [String: Any] {
        [
            "type": "custom_tool_call", "id": "ctc_1", "call_id": id, "name": name,
            "namespace": "paicer", "status": "completed", "input": text,
        ]
    }

    /// `until` cuts what is written after so many characters, without an end.
    static func stream(_ items: [[String: Any]], until: Int? = nil) -> String {
        var out = event(["type": "response.created", "response": ["id": "resp_1"]])
        for (index, item) in items.enumerated() {
            var started = item
            started["status"] = "in_progress"
            for key in ["arguments", "input"] where item[key] != nil { started[key] = "" }
            if item["content"] != nil { started["content"] = [Any]() }
            let place: [String: Any] = ["output_index": index, "item_id": item["id"]!]
            out += event(["type": "response.output_item.added", "item": started, "output_index": index])
            let text =
                item["input"] as? String ?? item["arguments"] as? String
                ?? (item["content"] as? [[String: Any]])?.first?["text"] as? String ?? ""
            let kind = [
                "message": "response.output_text.delta",
                "function_call": "response.function_call_arguments.delta",
                "custom_tool_call": "response.custom_tool_call_input.delta",
            ][item["type"] as! String] ?? ""
            for piece in pieces(String(text.prefix(until ?? text.count))) {
                out += event(place.merging(["type": kind, "delta": piece]) { $1 })
            }
            if until != nil { return out }
            out += event(["type": "response.output_item.done", "item": item, "output_index": index])
        }
        return out
            + event([
                "type": "response.completed",
                "response": ["id": "resp_1", "status": "completed", "usage": ["total_tokens": 1]],
            ])
    }

    private static func pieces(_ text: String) -> [String] {
        var rest = Substring(text), out: [String] = []
        while !rest.isEmpty {
            out.append(String(rest.prefix(7)))
            rest = rest.dropFirst(7)
        }
        return out
    }
}
