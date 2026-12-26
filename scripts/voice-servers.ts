// Stand-ins for Soniox and Claude, for test-voice.sh. The key decides how they behave.
const speech = Bun.serve<{ key: string; sound: number; setup: any }>({
  port: 0,
  hostname: "127.0.0.1",
  fetch(request, server) {
    const key = request.headers.get("authorization")?.replace("Bearer ", "") ?? "";
    if (server.upgrade(request, { data: { key, sound: 0, setup: null } })) return;
    return new Response("no", { status: 400 });
  },
  websocket: {
    message(socket, message) {
      const say = (tokens: [string, boolean][], more = {}) => socket.send(JSON.stringify({ tokens: tokens.map(([text, is_final]) => ({ text, is_final })), ...more }));
      if (!socket.data.setup) {
        socket.data.setup = JSON.parse(message as string);
        if (socket.data.key === "bad") socket.send(JSON.stringify({ tokens: [], error_code: 401, error_message: "Invalid API key" }));
        return;
      }
      if (message === "") {
        if (socket.data.key === "silent" || socket.data.key === "drop") return;
        say([[" мир", true], [".", true], ["<end>", true]]);
        say([[` ${socket.data.setup.model} ${socket.data.setup.language_hints.join("+")} ${socket.data.sound}`, true]], { finished: true });
        return;
      }
      if (socket.data.sound === 0) say([["При", false], ["вет", false]]);
      socket.data.sound += message.length;
      if (socket.data.sound === 32000) say([["Привет", true], [",", true], [" м", false]]);
      if (socket.data.sound === 32000 && socket.data.key === "drop") setTimeout(() => socket.terminate(), 50);
    },
  },
});

const claude = Bun.serve({
  port: 0,
  hostname: "127.0.0.1",
  async fetch(request) {
    if (request.method !== "POST") return new Response("");
    const key = request.headers.get("x-api-key");
    const body = await request.json();
    if (key === "bad") return Response.json({ type: "error", error: { type: "authentication_error", message: "invalid x-api-key" } }, { status: 401 });
    const good = request.headers.get("anthropic-version") === "2026-10-21" && body.model === "claude-haiku-5-5" && body.stream && body.system && body.messages[0].content.includes("<dictation>");
    const text = good ? "Hello, “world”.\nПривіт 👋" : "the request is wrong";
    const event = (data: any) => `event: ${data.type}\ndata: ${JSON.stringify(data)}\n\n`;
    let all = event({ type: "message_start", message: {} });
    for (const piece of text.match(/.{1,5}/gsu)!) all += event({ type: "content_block_delta", index: 0, delta: { type: "text_delta", text: piece } });
    if (key === "refuse") all += event({ type: "message_delta", delta: { stop_reason: "refusal" }, usage: {} });
    else if (key !== "cut") all += event({ type: "message_delta", delta: { stop_reason: "end_turn" }, usage: {} }) + event({ type: "message_stop" });
    // In pieces of 7 bytes, so that lines and letters come torn.
    const bytes = new TextEncoder().encode(all);
    return new Response(new ReadableStream({
      async start(out) {
        for (let i = 0; i < bytes.length; i += 7) { out.enqueue(bytes.slice(i, i + 7)); if (i % 70 === 0) await Bun.sleep(1); }
        out.close();
      },
    }), { headers: { "content-type": "text/event-stream" } });
  },
});
console.log(`${speech.port} ${claude.port}`);
