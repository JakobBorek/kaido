import WingsuitCore

/// The mouse, keyboard and screen as plain functions, for models without a toolset of their own. Names and fields
/// are the toolset's, so `ToolCodec` reads both the same way.
enum ComputerFunctions {
  static let all: [JSONValue] = [
    function("screenshot", "Take a fresh picture of the screen.", [:]),
    function(
      "zoom", "Look at a part of the screen up close, to read small text.",
      ["region": numbers(4, "x0, y0, x1, y1 in pixels of the latest full screenshot.")],
      ["region"]),
    function("left_click", "Click.", ["coordinate": point, "text": modifiers], ["coordinate"]),
    function("right_click", "Right-click.", ["coordinate": point], ["coordinate"]),
    function("middle_click", "Middle-click.", ["coordinate": point], ["coordinate"]),
    function("double_click", "Double-click.", ["coordinate": point], ["coordinate"]),
    function(
      "triple_click", "Triple-click, to select a line.", ["coordinate": point], ["coordinate"]),
    function(
      "left_click_drag", "Press at one point, move to the other and let go.",
      ["start_coordinate": point, "coordinate": point], ["start_coordinate", "coordinate"]),
    function(
      "mouse_move", "Move the pointer without clicking.", ["coordinate": point], ["coordinate"]),
    function(
      "scroll", "Scroll at a point.",
      [
        "coordinate": point,
        "scroll_direction": .object([
          "type": "string", "enum": ["up", "down", "left", "right"],
        ]),
        "scroll_amount": .object(["type": "integer", "description": "Steps of the wheel, 3 to 15."]
        ),
      ], ["coordinate", "scroll_direction", "scroll_amount"]),
    function(
      "type", "Type text into whatever has the keyboard.",
      ["text": .object(["type": "string"])], ["text"]),
    function(
      "key",
      "Press a key or a combination, such as Return, Escape, super+c or shift+Tab. super is Command.",
      [
        "text": .object(["type": "string"]),
        "repeat": .object(["type": "integer", "description": "How often. 1 if left out."]),
      ], ["text"]),
    function(
      "hold_key", "Hold a key down for some seconds.",
      ["text": .object(["type": "string"]), "duration": .object(["type": "number"])],
      ["text", "duration"]),
    function(
      "wait", "Wait some seconds. Only for something that visibly loads.",
      ["duration": .object(["type": "number"])], ["duration"]),
  ]

  static func function(_ tool: ToolDefinition) -> JSONValue {
    .object([
      "type": "function",
      "function": .object([
        "name": .string(tool.name), "description": .string(tool.description),
        "parameters": tool.inputSchema,
      ]),
    ])
  }

  private static let point = numbers(2, "x, y in pixels of the latest full screenshot.")
  private static let modifiers = JSONValue.object([
    "type": "string", "description": "Keys held down meanwhile, such as super or shift.",
  ])

  private static func numbers(_ count: Int, _ description: String) -> JSONValue {
    .object([
      "type": "array", "items": .object(["type": "number"]), "minItems": .int(count),
      "maxItems": .int(count), "description": .string(description),
    ])
  }

  private static func function(
    _ name: String, _ description: String, _ fields: [String: JSONValue], _ required: [String] = []
  ) -> JSONValue {
    .object([
      "type": "function",
      "function": .object([
        "name": .string(name), "description": .string(description),
        "parameters": .object([
          "type": "object", "properties": .object(fields),
          "required": .array(required.map { .string($0) }), "additionalProperties": false,
        ]),
      ]),
    ])
  }
}
