## Test for output schema extraction from `## returns:` doc-comment blocks.
import unittest, json, options, sequtils, tables
import ../src/nimcp/mcpmacros
import ../src/nimcp/types
import ../src/nimcp/server

# `mcpTool` must be used inside an `mcpServer` block: the generated handler wrapper
# uses the `closure` calling convention, which is invalid for a top-level routine.
let srv = mcpServer("output-schema-test", "1.0.0"):

  mcpTool:
    proc testToolWithOutputSchema(param1: string, param2: int = 42): string =
      ## This is a test tool with output schema.
      ## - param1: First parameter description
      ## - param2: Second parameter with default
      ##
      ## returns: {
      ##   "type": "object",
      ##   "properties": {
      ##     "result": {"type": "string", "description": "The result string"},
      ##     "count": {"type": "integer", "description": "Number of items processed"}
      ##   },
      ##   "required": ["result", "count"]
      ## }
      return "Test result"

  mcpTool:
    proc testToolWithoutOutputSchema(param: string): string =
      ## This tool has no output schema for backward compatibility test.
      ## - param: Input parameter
      return "No schema"

suite "Output schema extraction":
  test "Extracts output schema from doc comments":
    check "testToolWithOutputSchema" in srv.tools
    let tool = srv.tools["testToolWithOutputSchema"]
    check tool.outputSchema.isSome
    let schema = tool.outputSchema.get
    check schema["type"].getStr() == "object"
    check schema["properties"].hasKey("result")
    check schema["properties"].hasKey("count")
    check schema["required"].getElems().mapIt(it.getStr()) == @["result", "count"]

  test "Handles tools without output schema":
    check "testToolWithoutOutputSchema" in srv.tools
    check srv.tools["testToolWithoutOutputSchema"].outputSchema.isNone
