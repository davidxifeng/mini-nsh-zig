import { createText, insert, Picker } from "nsh";
import { attachmentFromPickedFile, attachmentFromPickedImage } from "./attachments";

async function run() {
  const [document, large] = await Picker.pickFiles({ multiple: true, maxSize: 10 });
  const text = await attachmentFromPickedFile(document);
  if (!text?.stagedPath || text.name !== "資料.txt" || text.textContent !== "Hello 桜\n" ||
      text.totalLines !== 2 || text.size !== 10) throw Error("text staging");
  const info = await attachmentFromPickedFile(large);
  if (info?.name !== "image.tif" || info.stagedPath || !info.textContent?.includes("too large"))
    throw Error("metadata-only attachment");
  const [photo] = await Picker.pickImages({multiple: true, limit: 4, maxDimension: 1280, quality: 0.88, format: "compatible"});
  const image = await attachmentFromPickedImage(photo);
  if (image.kind !== "image" || !image.stagedPath || image.mimeType !== "image/jpeg" ||
      !image.dataUri?.startsWith("data:image/jpeg;base64,/9j/")) throw Error("image staging");
  insert(1, createText("attachments passed"));
}
run();
