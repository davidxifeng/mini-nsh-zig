import { createText, insert } from "nsh";
async function check() {
  const data = new Uint8Array([0, 65, 66, 67]);
  const blob = new Blob([data.subarray(1, 3), "さくら"], {type: "Text/PLAIN"});
  data.fill(0);
  const file = new File([blob.slice(1), "🌸"], "桜.txt", {type: blob.type, lastModified: 123});
  if (!(file instanceof Blob) || file.name !== "桜.txt" || file.size !== 14 ||
      file.type !== "text/plain" || file.lastModified !== 123) throw Error("metadata");
  const bytes = await file.bytes();
  bytes.fill(0);
  if (await file.text() !== "Bさくら🌸" || await file.slice(-4).text() !== "🌸" ||
      await blob.slice(0, 2).text() !== "AB" || file.slice(9, 2).size !== 0) throw Error("slice");
  insert(1, createText("blob passed"));
}
check();
