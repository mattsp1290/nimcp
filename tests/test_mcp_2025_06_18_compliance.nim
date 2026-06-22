## MCP 2025-06-18 compliance smoke tests.
## Drives the server in-process via `handleRequest` (no transport/sockets).
## Covers: initialize version negotiation (current / back-compat / unknown),
## capability negotiation, and list/read/get/call for one tool, resource, prompt,
## and resource template, plus the HTTP protocol-version validator.

import unittest, json, options, tables
import ../src/nimcp
import ../src/nimcp/mummy_transport

proc initServer(protocolVersion: string = "2025-06-18"): McpServer =
  ## Build a server with one tool, resource, prompt, and template, then initialize it.
  result = newMcpServer("compliance-test", "1.0.0")

  let tool = McpTool(
    name: "echo_tool",
    description: some("Echoes its input"),
    inputSchema: %*{
      "type": "object",
      "properties": {"text": {"type": "string", "description": "Text to echo"}},
      "required": ["text"]
    },
    outputSchema: some(%*{
      "type": "object",
      "properties": {"echoed": {"type": "string"}},
      "required": ["echoed"]
    })
  )
  proc toolHandler(args: JsonNode): McpToolResult =
    McpToolResult(content: @[createTextContent("echo: " & args["text"].getStr())])
  result.registerTool(tool, toolHandler)

  let resource = McpResource(
    uri: "test://resource/1",
    name: "Test Resource",
    description: some("A compliance resource"),
    mimeType: some("text/plain")
  )
  proc resourceHandler(uri: string): McpResourceContents =
    McpResourceContents(uri: uri, mimeType: some("text/plain"),
                        content: @[createTextContent("content for " & uri)])
  result.registerResource(resource, resourceHandler)

  let prompt = McpPrompt(
    name: "greeting",
    description: some("A compliance prompt"),
    arguments: @[]
  )
  proc promptHandler(name: string, args: Table[string, JsonNode]): McpGetPromptResult =
    McpGetPromptResult(messages: @[McpPromptMessage(
      role: User, content: createTextContent("hello"))])
  result.registerPrompt(prompt, promptHandler)

  let resourceTemplate = McpResourceTemplate(
    uriTemplate: "test://item/{id}",
    name: "Item Template",
    description: some("A compliance template"),
    mimeType: some("text/plain")
  )
  proc templateHandler(uri: string, params: Table[string, string]): McpResourceContents =
    McpResourceContents(uri: uri, content: @[createTextContent("templated")])
  result.registerResourceTemplate(resourceTemplate, templateHandler)

  let initReq = JsonRpcRequest(
    jsonrpc: "2.0",
    id: some(JsonRpcId(kind: jridInt, num: 1)),
    `method`: "initialize",
    params: some(%*{"protocolVersion": protocolVersion, "capabilities": {}})
  )
  discard result.handleRequest(initReq)

proc call(server: McpServer, mtd: string, params: JsonNode = nil): JsonRpcResponse =
  let req = JsonRpcRequest(
    jsonrpc: "2.0",
    id: some(JsonRpcId(kind: jridInt, num: 99)),
    `method`: mtd,
    params: if params.isNil: none(JsonNode) else: some(params)
  )
  server.handleRequest(req)

suite "MCP 2025-06-18 compliance":

  test "initialize negotiation - current version":
    let server = initServer("2025-06-18")
    check server.initialized
    let req = JsonRpcRequest(
      jsonrpc: "2.0", id: some(JsonRpcId(kind: jridInt, num: 1)),
      `method`: "initialize",
      params: some(%*{"protocolVersion": "2025-06-18", "capabilities": {}}))
    let response = server.handleRequest(req)
    check response.error.isNone
    let result = response.result.get
    check result.hasKey("protocolVersion")
    check result.hasKey("serverInfo")
    check result.hasKey("capabilities")
    check result["protocolVersion"].getStr() == "2025-06-18"

  test "initialize negotiation - back-compat 2024-11-05":
    let server = initServer()
    let response = server.call("initialize",
      %*{"protocolVersion": "2024-11-05", "capabilities": {}})
    check response.error.isNone
    check response.result.get["protocolVersion"].getStr() == "2024-11-05"

  test "initialize negotiation - unknown version falls back to preferred":
    let server = initServer()
    let response = server.call("initialize",
      %*{"protocolVersion": "1999-01-01", "capabilities": {}})
    check response.error.isNone
    check response.result.get["protocolVersion"].getStr() == "2025-06-18"

  test "initialize advertises tools/resources/prompts capabilities":
    let server = initServer()
    let response = server.call("initialize",
      %*{"protocolVersion": "2025-06-18", "capabilities": {}})
    let caps = response.result.get["capabilities"]
    check caps.hasKey("tools")
    check caps.hasKey("resources")
    check caps.hasKey("prompts")

  test "tools/list and tools/call":
    let server = initServer()
    let listed = server.call("tools/list")
    check listed.error.isNone
    let tools = listed.result.get["tools"]
    check tools.len >= 1
    check tools[0].hasKey("name")
    check tools[0].hasKey("inputSchema")
    check tools[0].hasKey("outputSchema")

    let called = server.call("tools/call",
      %*{"name": "echo_tool", "arguments": {"text": "hi"}})
    check called.error.isNone
    let content = called.result.get["content"]
    check content.len >= 1
    check content[0]["type"].getStr() == "text"

  test "resources/list and resources/read":
    let server = initServer()
    let listed = server.call("resources/list")
    check listed.error.isNone
    check listed.result.get["resources"].len >= 1

    let read = server.call("resources/read", %*{"uri": "test://resource/1"})
    check read.error.isNone
    let content = read.result.get["content"]
    check content.len >= 1

  test "resources/templates/list":
    let server = initServer()
    let listed = server.call("resources/templates/list")
    check listed.error.isNone
    let templates = listed.result.get["resourceTemplates"]
    check templates.len >= 1
    check templates[0].hasKey("uriTemplate")
    check templates[0]["uriTemplate"].getStr() == "test://item/{id}"

  test "prompts/list and prompts/get":
    let server = initServer()
    let listed = server.call("prompts/list")
    check listed.error.isNone
    let prompts = listed.result.get["prompts"]
    check prompts.len >= 1
    check prompts[0].hasKey("name")

    let got = server.call("prompts/get", %*{"name": "greeting"})
    check got.error.isNone
    let messages = got.result.get["messages"]
    check messages.len >= 1
    check messages[0].hasKey("role")
    check messages[0].hasKey("content")

  test "protocol version negotiation helper":
    check "2025-06-18" in MCP_SUPPORTED_PROTOCOL_VERSIONS
    check "2024-11-05" in MCP_SUPPORTED_PROTOCOL_VERSIONS
    check negotiateProtocolVersion("2025-06-18") == "2025-06-18"
    check negotiateProtocolVersion("2024-11-05") == "2024-11-05"
    check negotiateProtocolVersion("bogus") == MCP_PROTOCOL_VERSION

  test "HTTP MCP-Protocol-Version validator":
    # Absent / supported versions produce no error; unsupported yields a 400 body.
    check protocolVersionError("").isNone
    check protocolVersionError("2025-06-18").isNone
    check protocolVersionError("2024-11-05").isNone
    let err = protocolVersionError("2030-01-01")
    check err.isSome
    check err.get["error"]["code"].getInt() == -32600
