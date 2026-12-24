/// Streams the way the API sends them, taken from the examples in
/// https://platform.claude.com/docs/en/build-with-claude/streaming. No key exists here, so nothing
/// was recorded from a real account.
package enum RecordedStreams {
  /// Text, then a tool call, with a ping in between.
  package static let toolUse = """
    event: message_start
    data: {"type":"message_start","message":{"id":"msg_014p7gG3wDgGV9EUtLvnow3U","type":"message","role":"assistant","model":"claude-opus-5-6","stop_sequence":null,"usage":{"input_tokens":472,"cache_creation_input_tokens":0,"cache_read_input_tokens":4520,"output_tokens":2},"content":[],"stop_reason":null}}

    event: content_block_start
    data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}

    event: ping
    data: {"type": "ping"}

    event: content_block_delta
    data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Okay, je vérifie — שלום 👩🏽‍💻"}}

    event: content_block_stop
    data: {"type":"content_block_stop","index":0}

    event: content_block_start
    data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"toolu_01T1x1fJ34qAmk2tNTrN7Up6","name":"left_click","input":{},"toolset_name":"computer"}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\\"coordinate\\":"}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":" [640, 401]}"}}

    event: content_block_stop
    data: {"type":"content_block_stop","index":1}

    event: message_delta
    data: {"type":"message_delta","delta":{"stop_reason":"tool_use","stop_sequence":null},"usage":{"output_tokens":89}}

    event: message_stop
    data: {"type":"message_stop"}


    """

  /// The event types `toolUse` contains, in order.
  package static let toolUseTypes = [
    "message_start", "content_block_start", "ping", "content_block_delta", "content_block_stop",
    "content_block_start", "content_block_delta", "content_block_delta", "content_block_stop",
    "message_delta", "message_stop",
  ]

  /// The start of a reply that then breaks off.
  package static let beginning = """
    event: message_start
    data: {"type":"message_start","message":{"id":"msg_1","type":"message","role":"assistant","model":"claude-opus-5-6","content":[],"usage":{"input_tokens":25,"output_tokens":1}}}

    event: content_block_start
    data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}


    """

  package static let ping = "event: ping\ndata: {\"type\": \"ping\"}\n\n"

  package static func error(_ type: String, _ message: String = "Overloaded") -> String {
    """
    event: error
    data: {"type": "error", "error": {"type": "\(type)", "message": "\(message)"}}


    """
  }
}
