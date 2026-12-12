import { Picker, createText, insert } from "nsh";
import { Picker as P, type PickedFile } from "nsh/picker";
async function invalid(p: Promise<unknown>) {
  try { await p; } catch (e) { if (e instanceof RangeError) return; throw e; }
  throw Error("invalid options accepted");
}
async function test() {
  if (P !== Picker) throw Error("picker identity");
  await invalid(P.pickFiles({maxSize:-1}));
  await invalid(P.pickFiles({filters:[{name:"bad",extensions:[]}]}));
  await invalid(P.pickImages({limit:0}));
  await invalid(P.pickImages({quality:1.1}));
  await invalid(P.pickImages({maxDimension:0}));
  const rows: PickedFile[] = await P.pickFiles({multiple:true, maxSize:10, filters:[{name:"test",extensions:["*.txt",".tif"]}]});
  if (!rows.length) {
    if ((await P.pickImages()).length) throw Error("cancel");
    insert(1, createText("cancelled"));
    return;
  }
  const [a,b] = rows;
  if (rows.length !== 2 || a.name !== "資料.txt" || a.type !== "text/plain" || a.size !== 10 || a.status !== "read" ||
      !(a.file instanceof File) || a.file.name !== a.name || a.file.type !== a.type || !(a.file.lastModified > 0) ||
      b.file !== null || b.name !== "image.tif" || b.status !== "tooLarge" || b.size < 11) throw Error("metadata");
  if ((await P.pickFiles()).length !== 1) throw Error("multiple");
  const buf = new Uint8Array(await a.file.arrayBuffer());
  buf.fill(0);
  if (await a.file.text() !== "Hello 桜\n" || await a.file.slice(6,9).text() !== "桜") throw Error("immutable");
  const [original] = await P.pickImages({multiple:true, format:"current"});
  if (original.size.width !== 2 || original.size.height !== 1 || original.file.type !== "image/tiff" ||
      (await original.file.bytes())[0] !== 73) throw Error("original image");
  const [converted] = await P.pickImages({multiple:true, maxDimension:1, quality:0.88, format:"compatible"});
  if (converted.size.width !== 1 || converted.size.height !== 1 || converted.file.type !== "image/jpeg" ||
      converted.file.name !== "image.jpg" || (await converted.file.bytes())[0] !== 255) throw Error("scaled image");
  insert(1, createText("picker passed"));
}
test();
