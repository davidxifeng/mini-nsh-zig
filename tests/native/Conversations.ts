import { host, createText, insert } from "nsh";
import { Zig } from "nsh-zig";
import { createConversationRepository, conversationStore } from "./conversationStore";

function check(value: unknown, label: string) {
  if (!value) throw Error(label);
}

async function exercise() {
  Zig.load(String(host.params.library));
  const sqlite = host.params.sqlite;
  const repo = sqlite ? conversationStore : createConversationRepository();
  const image = {id:"i1", kind:"image", name:"花.png", mimeType:"image/png", size:3, base64:"AID/"};
  const msg = {id:"m1", role:"user", status:"streaming", createdAt:42, content:"blossom さくら",
    attachments:[image, {...image, id:"i2"}]};
  const conv = {id:"chat", title:"花", model:"test", createdAt:42, updatedAt:43, messages:[msg]};
  if (host.params.write) {
    const saved = await repo.saveConversation(conv, [conv], conv.id);
    const files = saved.updatedAttachments.m1;
    check(files.length === 2 && files[0].blobFile && files[0].blobFile === files[1].blobFile, "dedup");
  }
  const loaded = await repo.loadAll();
  check(loaded?.activeId === conv.id && loaded.conversations.length === 1, "active id");
  const disk = loaded.conversations[0];
  const first = disk.messages[0];
  check(first.status === "stopped" && first.content === msg.content && !first.attachments[0].base64, "persistence");
  const restored = await repo.hydrateConversation(disk);
  check(restored.messages[0].attachments.every(a => a.base64 === image.base64), "hydration");
  if (sqlite) {
    const hits = await conversationStore.searchMessages("blossom");
    check(hits.length === 1 && hits[0].messageId === msg.id, "FTS5");
    await conversationStore.close();
  }
  Zig.unload();
  insert(1, createText("conversation passed"));
}
exercise();
