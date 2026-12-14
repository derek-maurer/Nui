#!/usr/bin/env node

import http from "node:http";
import zlib from "node:zlib";
import { createRequire } from "node:module";
const require = createRequire(import.meta.url);
const { WebSocketServer } = require("ws");
const sockets = new Map();

const port = Number(process.env.PORT ?? 8765);
// How long the simulated built-in tool stays in flight. The default keeps the
// smoke tests quick; the screenshot run stretches it so the active row and
// thinking dots can be captured reliably.
const toolDemoDelayMs = Number(process.env.TOOL_DEMO_DELAY_MS ?? 450);
// Token pace for the final answer. Slowing it down lets the screenshot run
// capture the markdown block while it is still streaming.
const chunkDelayMs = Number(process.env.STREAM_CHUNK_DELAY_MS ?? 15);
const user = {
  id: "user-native",
  email: "native@example.test",
  name: "Native Tester",
  role: "admin",
  profile_image_url: "",
  permissions: {},
};
const model = {
  id: "nui-native-mock",
  name: "Nui Native Mock",
  owned_by: "mock",
  object: "model",
  created: 1_767_225_600,
  direct: false,
};
const providerModels = [
  {
    id: "ollama.deepseek-v4.1-flash:1017",
    name: "DeepSeek V4.1 Flash",
    owned_by: "ollama",
    object: "model",
    created: 1_767_225_600,
    direct: false,
  },
  {
    id: "ollama.glm-5.3-flash",
    name: "GLM 5.3 Flash",
    owned_by: "ollama",
    object: "model",
    created: 1_767_225_600,
    direct: false,
  },
  {
    id: "opencode.qwen3-coder",
    name: "Qwen3 Coder",
    owned_by: "opencode",
    object: "model",
    created: 1_767_225_600,
    direct: false,
  },
];
const ollamaModels = new Map([
  [
    "llama-test:latest",
    { name: "llama-test:latest", size: 2_000_000, size_vram: 1_500_000 },
  ],
]);

const chats = new Map();
const notes = new Map();
const folders = new Map();
const automations = new Map();
const automationRuns = new Map();
const uploadedFiles = new Map();
const noteNow = () => Date.now() * 1_000_000;

// Seeded so the attachment-rendering QA chat survives mock restarts. The
// synthetic image is served by the `/api/v1/files/:id/content` route below.
{
  const now = Math.floor(Date.now() / 1000);
  chats.set("attachment-demo", {
    id: "attachment-demo",
    title: "Attachment rendering",
    created_at: now - 600,
    updated_at: now - 300,
    chat: {
      id: "attachment-demo",
      title: "Attachment rendering",
      models: [model.id],
      history: {
        currentId: "attachment-assistant",
        messages: {
          "attachment-user": {
            id: "attachment-user",
            parentId: null,
            childrenIds: ["attachment-assistant"],
            role: "user",
            content: "Here's the screenshot and the log file. Can you take a look?",
            timestamp: now - 320,
            models: [model.id],
            files: [
              {
                type: "image",
                id: "file-image-1",
                name: "Screenshot 2026-12-06.png",
                content_type: "image/png",
                size: 128_000,
                url: "file-image-1",
              },
              {
                type: "file",
                id: "file-log-1",
                name: "conversation-debug.log",
                content_type: "text/plain",
                size: 4_096,
                url: "file-log-1",
              },
            ],
          },
          "attachment-assistant": {
            id: "attachment-assistant",
            parentId: "attachment-user",
            childrenIds: [],
            role: "assistant",
            content:
              "Got both — the screenshot shows the layout, and the log confirms the connection. What should we tweak?",
            timestamp: now - 300,
            model: model.id,
            done: true,
          },
        },
      },
      messages: [],
    },
  });
}

function json(response, status, payload) {
  const body = JSON.stringify(payload);
  response.writeHead(status, {
    "Content-Type": "application/json",
    "Content-Length": Buffer.byteLength(body),
  });
  response.end(body);
}

async function readJSON(request) {
  const chunks = [];
  for await (const chunk of request) chunks.push(chunk);
  if (chunks.length === 0) return {};
  return JSON.parse(Buffer.concat(chunks).toString("utf8"));
}

const crcTable = (() => {
  const table = new Int32Array(256);
  for (let n = 0; n < 256; n++) {
    let value = n;
    for (let bit = 0; bit < 8; bit++) {
      value = value & 1 ? 0xedb88320 ^ (value >>> 1) : value >>> 1;
    }
    table[n] = value;
  }
  return table;
})();

function crc32(buffer) {
  let value = 0xffffffff;
  for (const byte of buffer) value = crcTable[(value ^ byte) & 0xff] ^ (value >>> 8);
  return (value ^ 0xffffffff) >>> 0;
}

function pngChunk(type, data) {
  const typeBuffer = Buffer.from(type, "ascii");
  const length = Buffer.alloc(4);
  length.writeUInt32BE(data.length);
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(Buffer.concat([typeBuffer, data])));
  return Buffer.concat([length, typeBuffer, data, crc]);
}

let demoAttachmentPng = null;
/// A synthetic screenshot used by the seeded attachment chat. Generated in
/// process so the mock stays dependency-free and no binary asset is checked in.
function attachmentDemoPng() {
  if (demoAttachmentPng) return demoAttachmentPng;
  const width = 900;
  const height = 560;
  const stride = width * 3 + 1;
  const raw = Buffer.alloc(stride * height);
  for (let y = 0; y < height; y++) {
    const row = y * stride;
    raw[row] = 0;
    for (let x = 0; x < width; x++) {
      const t = (x / width + y / height) / 2;
      let color = {
        r: Math.round(26 + (50 - 26) * t),
        g: Math.round(140 + (80 - 140) * t),
        b: Math.round(138 + (195 - 138) * t),
      };
      const inCard = x > 60 && x < width - 60 && y > 60 && y < height - 60;
      if (inCard) color = { r: 250, g: 250, b: 252 };
      const line = [120, 180, 240, 300].some((ly) => Math.abs(y - ly) < 8);
      if (inCard && line && x > 110 && x < width - 160) {
        color = { r: 205, g: 214, b: 224 };
      }
      if (inCard && x > 110 && x < 250 && y > 440 && y < 480) {
        color = { r: 26, g: 140, b: 138 };
      }
      const index = row + 1 + x * 3;
      raw[index] = color.r;
      raw[index + 1] = color.g;
      raw[index + 2] = color.b;
    }
  }
  const header = Buffer.alloc(13);
  header.writeUInt32BE(width, 0);
  header.writeUInt32BE(height, 4);
  header[8] = 8;
  header[9] = 2;
  demoAttachmentPng = Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    pngChunk("IHDR", header),
    pngChunk("IDAT", zlib.deflateSync(raw)),
    pngChunk("IEND", Buffer.alloc(0)),
  ]);
  return demoAttachmentPng;
}

const markdown = `# Native streaming

This response came from **NuiCore** and a \`mock Open WebUI server\` [1] [2].

| Feature | State |
| --- | --- |
| Markdown | Ready |
| Streaming | Active |

\`\`\`swift
let message = "Hello from native Swift"
\`\`\`

- Tables render natively
- Code stays selectable
- The stream is persisted
`;

const mediaMarkdown = `# Native media

A still from the mock server:

![A misty mountain lake](http://127.0.0.1:8765/api/v1/files/media-demo/content)

And a video to play:

https://youtu.be/aqz-KE-bpKQ
`;

const server = http.createServer(async (request, response) => {
  const url = new URL(request.url, `http://${request.headers.host}`);
  const path = url.pathname;
  console.log(`${request.method} ${path}`);

  const fileContent = path.match(/^\/api\/v1\/files\/([^/]+)\/content$/);
  if (request.method === "GET" && fileContent) {
    const id = decodeURIComponent(fileContent[1]);
    const uploaded = uploadedFiles.get(id);
    if (uploaded) {
      response.writeHead(200, {
        "Content-Type": uploaded.contentType,
        "Content-Length": uploaded.bytes.length,
        "Cache-Control": "no-store",
      });
      response.end(uploaded.bytes);
      return;
    }
    if (id === "file-log-1" || id === "demo-log") {
      const log = [
        "[12:00:01] connecting to mock server",
        "[12:00:02] websocket connected",
        "[12:00:03] assistant responded",
      ].join("\n");
      response.writeHead(200, {
        "Content-Type": "text/plain; charset=utf-8",
        "Content-Length": Buffer.byteLength(log),
      });
      response.end(log);
      return;
    }
    const png = attachmentDemoPng();
    response.writeHead(200, {
      "Content-Type": "image/png",
      "Content-Length": png.length,
      "Cache-Control": "no-store",
    });
    response.end(png);
    return;
  }

  const fileProcessing = path.match(
    /^\/api\/v1\/files\/([^/]+)\/process\/status$/
  );
  if (request.method === "GET" && fileProcessing) {
    json(response, 200, { status: "completed" });
    return;
  }

  if (request.method === "POST" && path === "/api/v1/files/") {
    const chunks = [];
    for await (const chunk of request) chunks.push(chunk);
    const body = Buffer.concat(chunks);
    const headerEnd = body.indexOf("\r\n\r\n");
    if (headerEnd < 0) {
      json(response, 400, { detail: "Invalid upload body" });
      return;
    }
    const headers = body.slice(0, headerEnd).toString("utf8");
    const filename = /filename="([^"]*)"/.exec(headers)?.[1] ?? "upload";
    const contentType =
      /Content-Type:\s*([^\r\n]+)/i.exec(headers)?.[1]?.trim() ??
      "application/octet-stream";
    const contentEnd = body.lastIndexOf("\r\n--");
    const bytes = body.slice(
      headerEnd + 4,
      contentEnd > headerEnd ? contentEnd : body.length
    );
    const id = `upload-${uploadedFiles.size + 1}`;
    uploadedFiles.set(id, { bytes, contentType, name: filename });
    json(response, 200, {
      id,
      name: filename,
      content_type: contentType,
      size: bytes.length,
      url: id,
      status: "completed",
    });
    return;
  }

  if (request.method === "GET" && path === "/api/jobs") {
    json(response, 200, {
      jobs: [
        {
          id: "job-nightly",
          name: "Nightly digest",
          prompt: "Summarize today",
          schedule: "0 9 * * *",
          disabled: false,
        },
        {
          id: "job-weekly",
          name: "Weekly review",
          prompt: "Review the week",
          schedule: "0 18 * * 5",
          disabled: true,
        },
      ],
    });
    return;
  }

  if (request.method === "GET" && path === "/v1/skills") {
    json(response, 200, [
      { id: "skill-summarize", name: "Summarize" },
      { id: "skill-notes", name: "Notes" },
    ]);
    return;
  }

  if (request.method === "GET" && path === "/v1/toolsets") {
    json(response, 200, [{ id: "ts-workspace", name: "Workspace tools" }]);
    return;
  }

  if (request.method === "GET" && path === "/api/v1/tools/") {
    json(response, 200, [
      {
        id: "web_search",
        name: "Web Search",
        authenticated: true,
        meta: { description: "Search the web" },
      },
      {
        id: "server:mcp:files",
        name: "Files MCP",
        authenticated: false,
        meta: { description: "Read and write workspace files" },
      },
    ]);
    return;
  }

  if (
    request.method === "DELETE" &&
    path.startsWith("/api/v1/auths/oauth/sessions/")
  ) {
    json(response, 200, { status: true });
    return;
  }

  if (request.method === "GET" && path === "/api/ps") {
    // Open WebUI's lifecycle screen and the Ollama backend admin share this
    // route, so serve the running Open WebUI model plus the mutable Ollama
    // model set used by the Ollama delete/pull flow.
    json(response, 200, {
      models: [
        {
          name: "llama3.2:latest",
          size: 2019393189,
          size_vram: 2019393189,
          expires_at: "2026-12-02T12:00:00Z",
        },
        ...Array.from(ollamaModels.values()),
      ],
    });
    return;
  }

  if (request.method === "POST" && path === "/api/pull") {
    // Shared by Open WebUI's lifecycle screen and the Ollama backend admin.
    const body = await readJSON(request);
    const name = body.name ?? body.model ?? "model";
    if (!ollamaModels.has(name)) {
      ollamaModels.set(name, {
        name,
        size: 4_000_000,
        size_vram: 3_000_000,
      });
    }
    response.writeHead(200, { "Content-Type": "application/x-ndjson" });
    response.end(
      [
        JSON.stringify({ status: "pulling manifest" }),
        JSON.stringify({ status: "pulling", completed: 50, total: 100 }),
        JSON.stringify({ status: "success", name }),
      ].join("\n") + "\n"
    );
    return;
  }

  if (request.method === "DELETE" && path === "/api/delete") {
    const body = await readJSON(request);
    const name = body.name ?? body.model;
    if (name) ollamaModels.delete(name);
    json(response, 200, { status: true });
    return;
  }

  if (request.method === "GET" && path === "/api/v1/audio/voices") {
    json(response, 200, {
      voices: [
        { id: "mock-verse", name: "Mock Verse" },
        "mock-alloy",
      ],
    });
    return;
  }

  if (request.method === "POST" && path === "/api/v1/audio/speech") {
    await readJSON(request);
    const body = Buffer.from([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0]);
    response.writeHead(200, {
      "Content-Type": "audio/wav",
      "Content-Length": body.length,
    });
    response.end(body);
    return;
  }

  if (request.method === "POST" && path === "/api/v1/audio/transcriptions") {
    json(response, 200, { text: "mock transcript" });
    return;
  }

  if (request.method === "GET" && path === "/v1/models") {
    if (!(request.headers.authorization ?? "").startsWith("Bearer ")) {
      json(response, 401, { error: { message: "Missing bearer token" } });
      return;
    }
    json(response, 200, {
      data: [
        {
          id: "direct-mock",
          name: "Direct Mock",
          owned_by: "mock",
          object: "model",
        },
      ],
    });
    return;
  }

  if (request.method === "POST" && path === "/v1/chat/completions") {
    const body = await readJSON(request);
    const messages = body.messages ?? [];
    const hasToolResult = messages.some((message) => message.role === "tool");
    const toolName = body.tools?.[0]?.function?.name;
    response.writeHead(200, {
      "Content-Type": "text/event-stream",
      "Cache-Control": "no-cache",
      Connection: "keep-alive",
    });

    if (toolName && !hasToolResult) {
      response.write(
        `data: ${JSON.stringify({
          choices: [
            {
              delta: {
                tool_calls: [
                  {
                    index: 0,
                    id: "call-mock-1",
                    function: {
                      name: toolName,
                      arguments: JSON.stringify({ path: "/tmp/native" }),
                    },
                  },
                ],
              },
            },
          ],
        })}\n\n`
      );
      response.write(
        `data: ${JSON.stringify({
          choices: [{ delta: {}, finish_reason: "tool_calls" }],
        })}\n\n`
      );
      response.write("data: [DONE]\n\n");
      response.end();
      return;
    }

    const chunks = hasToolResult
      ? ["Tool ", "finished."]
      : ["Direct ", "native ", "streaming ", "response."];
    for (const content of chunks) {
      response.write(
        `data: ${JSON.stringify({ choices: [{ delta: { content } }] })}\n\n`
      );
      await new Promise((resolve) => setTimeout(resolve, 15));
    }
    response.write("data: [DONE]\n\n");
    response.end();
    return;
  }

  if (request.method === "POST" && path === "/mcp") {
    const body = await readJSON(request);
    if (body.method === "notifications/initialized") {
      response.writeHead(202);
      response.end();
      return;
    }
    const id = body.id ?? 0;
    let result = {};
    if (body.method === "initialize") {
      result = { protocolVersion: "2025-03-26" };
      response.setHeader("Mcp-Session-Id", "mcp-mock-session");
    } else if (body.method === "tools/list") {
      result = {
        tools: [
          {
            name: "read",
            description: "Read a file",
            inputSchema: {
              type: "object",
              properties: { path: { type: "string" } },
            },
          },
        ],
      };
    } else if (body.method === "tools/call") {
      result = {
        content: [{ type: "text", text: "mock file contents" }],
        isError: false,
      };
    }
    json(response, 200, { jsonrpc: "2.0", id, result });
    return;
  }

  if (request.method === "POST" && path === "/api/v1/auths/signin") {
    const body = await readJSON(request);
    if (body.email !== user.email || body.password !== "native-pass") {
      json(response, 401, { detail: "Invalid email or password" });
      return;
    }
    json(response, 200, { ...user, token: "native-mock-token" });
    return;
  }

  if (request.method === "GET" && path === "/api/v1/auths/") {
    if (request.headers.authorization !== "Bearer native-mock-token") {
      json(response, 401, { detail: "Invalid token" });
      return;
    }
    json(response, 200, user);
    return;
  }

  if (request.method === "GET" && path === "/api/tags") {
    json(response, 200, {
      models: Array.from(ollamaModels.values()).map((entry) => ({
        name: entry.name,
        model: entry.name,
        size: entry.size,
      })),
    });
    return;
  }

  if (request.method === "POST" && path === "/api/chat") {
    await readJSON(request);
    response.writeHead(200, {
      "Content-Type": "application/x-ndjson",
      "Cache-Control": "no-cache",
    });
    for (const content of ["Ollama ", "native ", "response."]) {
      response.write(
        `${JSON.stringify({ message: { content }, done: false })}\n`
      );
      await new Promise((resolve) => setTimeout(resolve, 10));
    }
    response.write(`${JSON.stringify({ message: { content: "" }, done: true })}\n`);
    response.end();
    return;
  }

  if (request.method === "GET" && path === "/api/config") {
    json(response, 200, {
      features: {
        enable_web_search: true,
        enable_notes: true,
        enable_automations: true,
      },
      permissions: { features: { web_search: true } },
      audio: { realtime: false },
    });
    return;
  }

  if (request.method === "GET" && path === "/api/models") {
    json(response, 200, { data: [model, ...providerModels] });
    return;
  }

  if (request.method === "GET" && path === "/api/v1/notes/") {
    json(response, 200, Array.from(notes.values()).sort((a, b) => b.updated_at - a.updated_at));
    return;
  }

  if (request.method === "GET" && path === "/api/v1/notes/pinned") {
    json(response, 200, Array.from(notes.values()).filter((note) => note.is_pinned));
    return;
  }

  if (request.method === "POST" && path === "/api/v1/notes/create") {
    const body = await readJSON(request);
    const id = crypto.randomUUID();
    const timestamp = noteNow();
    const note = {
      id,
      user_id: user.id,
      title: body.title ?? "Untitled",
      data: body.data ?? null,
      meta: null,
      is_pinned: false,
      access_grants: [],
      write_access: true,
      created_at: timestamp,
      updated_at: timestamp,
    };
    notes.set(id, note);
    json(response, 200, note);
    return;
  }

  if (path.startsWith("/api/v1/notes/")) {
    const rest = path.slice("/api/v1/notes/".length);
    const [id, action] = rest.split("/");
    const existing = notes.get(decodeURIComponent(id));
    if (!existing) {
      json(response, 404, { detail: "Note not found" });
      return;
    }
    if (request.method === "GET" && !action) {
      json(response, 200, existing);
      return;
    }
    if (request.method === "POST" && action === "update") {
      const body = await readJSON(request);
      const updated = {
        ...existing,
        title: body.title ?? existing.title,
        data: body.data ?? existing.data,
        updated_at: noteNow(),
      };
      notes.set(existing.id, updated);
      json(response, 200, updated);
      return;
    }
    if (request.method === "POST" && action === "pin") {
      const updated = {
        ...existing,
        is_pinned: !existing.is_pinned,
        updated_at: noteNow(),
      };
      notes.set(existing.id, updated);
      json(response, 200, updated);
      return;
    }
    if (request.method === "DELETE" && action === "delete") {
      notes.delete(existing.id);
      json(response, 200, {});
      return;
    }
  }

  if (request.method === "GET" && path === "/api/v1/automations/list") {
    const items = Array.from(automations.values()).filter((automation) => {
      const status = url.searchParams.get("status");
      if (status === "active") return automation.is_active;
      if (status === "paused") return !automation.is_active;
      return true;
    });
    json(response, 200, { items, total: items.length });
    return;
  }

  if (request.method === "POST" && path === "/api/v1/automations/create") {
    const body = await readJSON(request);
    const id = crypto.randomUUID();
    const timestamp = noteNow();
    const automation = {
      id,
      user_id: user.id,
      folder_id: body.folder_id ?? null,
      name: body.name ?? "Automation",
      data: body.data ?? { prompt: "", model_id: model.id, rrule: "RRULE:FREQ=DAILY" },
      meta: null,
      is_active: true,
      last_run_at: null,
      next_run_at: timestamp + 86_400_000_000_000,
      created_at: timestamp,
      updated_at: timestamp,
      last_run: null,
      next_runs: [timestamp + 86_400_000_000_000],
    };
    automations.set(id, automation);
    automationRuns.set(id, []);
    json(response, 200, automation);
    return;
  }

  if (path.startsWith("/api/v1/automations/")) {
    const rest = path.slice("/api/v1/automations/".length);
    const [rawID, action] = rest.split("/");
    const id = decodeURIComponent(rawID);
    const existing = automations.get(id);
    if (!existing) {
      json(response, 404, { detail: "Automation not found" });
      return;
    }
    if (request.method === "GET" && action === "runs") {
      json(response, 200, automationRuns.get(id) ?? []);
      return;
    }
    if (request.method === "GET" && !action) {
      json(response, 200, existing);
      return;
    }
    if (request.method === "POST" && action === "toggle") {
      const updated = {
        ...existing,
        is_active: !existing.is_active,
        updated_at: noteNow(),
      };
      automations.set(id, updated);
      json(response, 200, updated);
      return;
    }
    if (request.method === "POST" && action === "run") {
      const timestamp = noteNow();
      const run = {
        id: crypto.randomUUID(),
        automation_id: id,
        chat_id: null,
        status: "success",
        error: null,
        created_at: timestamp,
      };
      automationRuns.get(id).unshift(run);
      const updated = {
        ...existing,
        last_run_at: timestamp,
        last_run: run,
        updated_at: timestamp,
      };
      automations.set(id, updated);
      json(response, 200, updated);
      return;
    }
    if (request.method === "DELETE" && action === "delete") {
      automations.delete(id);
      automationRuns.delete(id);
      json(response, 200, {});
      return;
    }
  }

  if (request.method === "GET" && path === "/api/v1/folders/") {
    json(response, 200, Array.from(folders.values()));
    return;
  }

  if (request.method === "POST" && path === "/api/v1/folders/") {
    const body = await readJSON(request);
    const id = crypto.randomUUID();
    const now = Math.floor(Date.now() / 1000);
    const folder = {
      id,
      name: body.name ?? "Folder",
      parent_id: null,
      is_expanded: false,
      data: { system_prompt: "", files: [] },
      created_at: now,
      updated_at: now,
    };
    folders.set(id, folder);
    json(response, 200, folder);
    return;
  }

  if (path.startsWith("/api/v1/folders/")) {
    const rest = path.slice("/api/v1/folders/".length);
    const [rawID, action] = rest.split("/");
    const id = decodeURIComponent(rawID);
    const existing = folders.get(id);
    if (!existing) {
      json(response, 404, { detail: "Folder not found" });
      return;
    }
    if (request.method === "GET" && !action) {
      json(response, 200, existing);
      return;
    }
    if (request.method === "POST" && action === "update") {
      const body = await readJSON(request);
      const updated = {
        ...existing,
        ...(body.name !== undefined && { name: body.name }),
        ...(body.data !== undefined && { data: { ...existing.data, ...body.data } }),
        updated_at: Math.floor(Date.now() / 1000),
      };
      folders.set(id, updated);
      json(response, 200, updated);
      return;
    }
    if (request.method === "DELETE" && !action) {
      folders.delete(id);
      json(response, 200, {});
      return;
    }
  }

  if (request.method === "GET" && path.startsWith("/api/v1/chats/folder/")) {
    const id = decodeURIComponent(path.slice("/api/v1/chats/folder/".length));
    json(
      response,
      200,
      Array.from(chats.values()).filter((chat) => chat.folder_id === id)
    );
    return;
  }

  if (request.method === "POST" && /^\/api\/v1\/chats\/[^/]+\/folder$/.test(path)) {
    const id = decodeURIComponent(path.split("/")[4]);
    const existing = chats.get(id);
    if (!existing) {
      json(response, 404, { detail: "Chat not found" });
      return;
    }
    const body = await readJSON(request);
    const updated = { ...existing, folder_id: body.folder_id ?? null };
    chats.set(id, updated);
    json(response, 200, updated);
    return;
  }

  if (request.method === "GET" && path === "/api/v1/chats/archived") {
    json(
      response,
      200,
      Array.from(chats.values())
        .filter((chat) => chat.archived)
        .sort((a, b) => b.updated_at - a.updated_at)
        .map(({ id, title, created_at, updated_at, pinned, folder_id }) => ({
          id,
          title,
          created_at,
          updated_at,
          pinned: Boolean(pinned),
          folder_id: folder_id ?? null,
          archived: true,
        }))
    );
    return;
  }

  if (
    request.method === "POST" &&
    /^\/api\/v1\/chats\/[^/]+\/archive$/.test(path)
  ) {
    const id = decodeURIComponent(path.split("/")[4]);
    const existing = chats.get(id);
    if (!existing) {
      json(response, 404, { detail: "Chat not found" });
      return;
    }
    const updated = { ...existing, archived: !existing.archived };
    chats.set(id, updated);
    json(response, 200, updated);
    return;
  }

  if (request.method === "GET" && path === "/api/v1/chats/") {
    json(
      response,
      200,
      Array.from(chats.values())
        .filter((chat) => !chat.archived)
        .sort((a, b) => b.updated_at - a.updated_at)
        .map(({ id, title, created_at, updated_at, pinned, folder_id }) => ({
          id,
          title,
          created_at,
          updated_at,
          pinned: Boolean(pinned),
          folder_id: folder_id ?? null,
        }))
    );
    return;
  }

  if (request.method === "POST" && path === "/api/v1/chats/new") {
    const body = await readJSON(request);
    const chat = body.chat ?? {};
    const id = chat.id ?? crypto.randomUUID();
    const now = Math.floor(Date.now() / 1000);
    const stored = {
      id,
      title: chat.title ?? "New Chat",
      chat: { ...chat, id },
      created_at: now,
      updated_at: now,
    };
    chats.set(id, stored);
    json(response, 200, stored);
    return;
  }

  const chatAction = path.match(
    /^\/api\/v1\/chats\/([^/]+)\/(pinned|pin|archive|clone|share)$/
  );
  if (chatAction) {
    const id = decodeURIComponent(chatAction[1]);
    const action = chatAction[2];
    const existing = chats.get(id);
    if (!existing) {
      json(response, 404, { detail: "Chat not found" });
      return;
    }
    if (action === "pinned" && request.method === "GET") {
      json(response, 200, Boolean(existing.pinned));
      return;
    }
    if (action === "pin" && request.method === "POST") {
      const body = await readJSON(request);
      existing.pinned = Boolean(body.is_pinned);
      existing.updated_at = Math.floor(Date.now() / 1000);
      chats.set(id, existing);
      json(response, 200, existing);
      return;
    }
    if (action === "archive" && request.method === "POST") {
      existing.archived = !existing.archived;
      chats.set(id, existing);
      json(response, 200, existing);
      return;
    }
    if (action === "clone" && request.method === "POST") {
      const now = Math.floor(Date.now() / 1000);
      const cloneId = crypto.randomUUID();
      const clone = JSON.parse(JSON.stringify(existing));
      clone.id = cloneId;
      clone.title = `Copy of ${existing.title ?? "Chat"}`;
      clone.pinned = false;
      clone.archived = false;
      clone.created_at = now;
      clone.updated_at = now;
      clone.chat = { ...(clone.chat ?? {}), id: cloneId };
      chats.set(cloneId, clone);
      json(response, 200, { id: cloneId });
      return;
    }
    if (action === "share" && request.method === "POST") {
      json(response, 200, { share_id: `share-${id}` });
      return;
    }
  }

  if (request.method === "POST" && path.startsWith("/api/v1/chats/")) {
    const id = decodeURIComponent(path.slice("/api/v1/chats/".length));
    const existing = chats.get(id);
    if (!existing) {
      json(response, 404, { detail: "Chat not found" });
      return;
    }
    const body = await readJSON(request);
    const chat = body.chat ?? existing.chat;
    const stored = {
      ...existing,
      title: chat.title ?? existing.title,
      chat: { ...chat, id },
      updated_at: Math.floor(Date.now() / 1000),
    };
    chats.set(id, stored);
    json(response, 200, stored);
    return;
  }

  if (request.method === "GET" && path.startsWith("/api/v1/chats/")) {
    const id = decodeURIComponent(path.slice("/api/v1/chats/".length));
    const stored = chats.get(id);
    if (!stored) {
      json(response, 404, { detail: "Chat not found" });
      return;
    }
    json(response, 200, stored);
    return;
  }

  if (request.method === "POST" && path === "/api/chat/completions") {
    const body = await readJSON(request);
    console.log(`completion session=${body.session_id ?? "sse"}`);

    if (body.session_id) {
      const stored = chats.get(body.chat_id);
      const socket = sockets.get(body.session_id);
      if (!stored || !socket) {
        json(response, 400, { detail: "Socket session or chat is missing" });
        return;
      }
      const assistantId = body.id;
      const user = body.user_message;
      const answer = /media|youtube/i.test(user?.content ?? "")
        ? mediaMarkdown
        : markdown;
      const history = stored.chat.history ?? { messages: {}, currentId: null };
      if (user?.id) {
        history.messages[user.id] = {
          ...user,
          parentId: user.parentId ?? null,
          childrenIds: [assistantId],
          role: "user",
          content: user.content ?? "",
          timestamp: user.timestamp ?? Math.floor(Date.now() / 1000),
        };
        history.currentId = user.id;
      }
      history.messages[assistantId] = {
        id: assistantId,
        parentId: user?.id ?? null,
        childrenIds: [],
        role: "assistant",
        content: answer,
        reasoning:
          "The user wants a native streaming demo. Answer with Markdown, a table, code, and a source citation.",
        model: body.model,
        modelName: body.model,
        modelIdx: 0,
        done: true,
        sources: [
          {
            document: ["Swift.org — Blog", "SwiftUI | Apple Developer"],
            metadata: [
              {
                source: "https://www.swift.org/blog/",
                title: "Swift.org — Blog",
                name: "Swift.org",
              },
              {
                source: "https://developer.apple.com/documentation/swiftui",
                title: "SwiftUI | Apple Developer",
              },
            ],
          },
        ],
        timestamp: Math.floor(Date.now() / 1000),
      };
      history.currentId = assistantId;
      stored.chat.history = history;
      stored.chat.messages = Object.values(history.messages);
      stored.updated_at = Math.floor(Date.now() / 1000);
      chats.set(stored.id, stored);

      json(response, 200, { status: true, task_ids: ["task-native"] });
      const emit = (payload) =>
        socket.send(`42${JSON.stringify(["events", payload])}`);
      setTimeout(async () => {
        emit({
          chat_id: stored.id,
          message_id: assistantId,
          data: {
            type: "response:completion",
            data: {
              type: "response.reasoning_text.delta",
              delta:
                "The user wants a native streaming demo. Answer with Markdown, a table, code, and a source citation.",
            },
          },
        });
        // Exercise the native function-calling status path: Open WebUI does
        // not emit a `status` event for built-in tools, it streams the call
        // itself. A web-search/fetch request simulates that pause and resume.
        const toolDemo = /web search|search the web|fetch/i.test(
          user?.content ?? ""
        );
        if (toolDemo) {
          const searchDemo = /web search|search the web/i.test(
            user?.content ?? ""
          );
          const toolName = searchDemo ? "search_web" : "fetch_url";
          const callId = searchDemo ? "call-search-demo" : "call-fetch-demo";
          emit({
            chat_id: stored.id,
            message_id: assistantId,
            data: {
              type: "response:completion",
              data: {
                type: "response.output_text.delta",
                delta: searchDemo
                  ? "I'll search the web for that."
                  : "I'll fetch that post to see what it says.",
              },
            },
          });
          emit({
            chat_id: stored.id,
            message_id: assistantId,
            data: {
              type: "response:completion",
              data: {
                type: "response.output_item.added",
                item: {
                  type: "function_call",
                  id: callId,
                  call_id: callId,
                  name: toolName,
                  arguments: JSON.stringify(
                    searchDemo
                      ? { query: "native UI" }
                      : { url: "https://example.com" }
                  ),
                  status: "in_progress",
                },
              },
            },
          });
          await new Promise((resolve) => setTimeout(resolve, toolDemoDelayMs));
          emit({
            chat_id: stored.id,
            message_id: assistantId,
            data: {
              type: "chat:completion",
              data: {
                output: [
                  {
                    type: "function_call",
                    id: callId,
                    call_id: callId,
                    name: toolName,
                    arguments: "{}",
                    status: "completed",
                  },
                  {
                    type: "function_call_output",
                    id: searchDemo ? "fco-search-demo" : "fco-demo",
                    call_id: callId,
                    output: [{ type: "input_text", text: "mock result" }],
                    status: "completed",
                  },
                ],
              },
            },
          });
          await new Promise((resolve) => setTimeout(resolve, 120));
        }
        const chunks = answer.match(/[\s\S]{1,30}/g) ?? [answer];
        for (const content of chunks) {
          emit({
            chat_id: stored.id,
            message_id: assistantId,
            data: {
              type: "response:completion",
              data: { type: "response.output_text.delta", delta: content },
            },
          });
          await new Promise((resolve) => setTimeout(resolve, chunkDelayMs));
        }
        emit({
          chat_id: stored.id,
          message_id: assistantId,
          data: {
            type: "chat:completion",
            data: {
              sources: [
                {
                  document: ["Swift.org — Blog", "SwiftUI | Apple Developer"],
                  metadata: [
                    {
                      source: "https://www.swift.org/blog/",
                      title: "Swift.org — Blog",
                      name: "Swift.org",
                    },
                    {
                      source: "https://developer.apple.com/documentation/swiftui",
                      title: "SwiftUI | Apple Developer",
                    },
                  ],
                },
              ],
            },
          },
        });
        emit({
          chat_id: stored.id,
          message_id: assistantId,
          data: {
            type: "chat:completion",
            data: { content: answer, done: true },
          },
        });
      }, 10);
      return;
    }

    response.writeHead(200, {
      "Content-Type": "text/event-stream",
      "Cache-Control": "no-cache",
      Connection: "keep-alive",
    });
    const lastUser = Array.isArray(body.messages)
      ? [...body.messages].reverse().find((message) => message.role === "user")
          ?.content ?? ""
      : "";
    const answer = /media|youtube/i.test(lastUser) ? mediaMarkdown : markdown;
    const chunks = answer.match(/[\s\S]{1,36}/g) ?? [answer];
    for (const content of chunks) {
      response.write(
        `data: ${JSON.stringify({ choices: [{ delta: { content } }] })}\n\n`
      );
      await new Promise((resolve) => setTimeout(resolve, 18));
    }
    response.write("data: [DONE]\n\n");
    response.end();
    return;
  }

  json(response, 404, { detail: `No mock route for ${request.method} ${path}` });
});

const wss = new WebSocketServer({ noServer: true });

server.on("upgrade", (request, socket, head) => {
  const path = new URL(request.url, `http://${request.headers.host}`).pathname;
  if (!path.endsWith("/ws/socket.io/")) {
    socket.destroy();
    return;
  }
  wss.handleUpgrade(request, socket, head, (ws) => {
    wss.emit("connection", ws, request);
  });
});

wss.on("connection", (ws) => {
  console.log("Socket.IO WebSocket connected");
  ws.send(
    `0${JSON.stringify({
      sid: `engine-${crypto.randomUUID()}`,
      upgrades: [],
      pingInterval: 25_000,
      pingTimeout: 20_000,
    })}`
  );
  ws.on("message", (raw) => {
    const packet = raw.toString();
    if (packet.startsWith("40")) {
      const session = `socket-${crypto.randomUUID()}`;
      sockets.set(session, ws);
      ws.socketSession = session;
      console.log(`Socket.IO session ${session}`);
      ws.send(`40${JSON.stringify({ sid: session })}`);
    }
  });
  ws.on("close", () => {
    if (ws.socketSession) sockets.delete(ws.socketSession);
  });
});

server.listen(port, "127.0.0.1", () => {
  console.log(`Nui mock Open WebUI listening on http://127.0.0.1:${port}`);
});
