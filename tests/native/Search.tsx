import { mount, signal, Text, View } from "nsh";
import { Input } from "nsh/base";
import { Vault } from "stoatmd/native";
import { librarySearch } from "./librarySearch";
import { root } from "./fixture";

const vault = Vault.open(root);
vault.create("one.md", "before");
vault.create("two.md", "not a match");
const loaded = signal("loading");
const query = signal("old");
const search = librarySearch(() => vault, query, () => 0);
mount(() => <View>
  <Input testID="query" value={query()} onChange={({value}) => query.set(value)} />
  <Text>{loaded()}</Text>
  <Text>{String(search.pending())}:{search.matches().join(",")}:{search.error()}</Text>
</View>);

async function run() {
  const missing = vault.readAsync("missing.md");
  const invalid = vault.readAsync(null as any);
  if (!(missing instanceof Promise && invalid instanceof Promise)) throw Error("promise");
  const [file, rows, ioError, argError] = await Promise.all([
    vault.readAsync("one.md"),
    vault.listRecursiveAsync(""),
    missing.catch(e => e instanceof Error),
    invalid.catch(e => e instanceof TypeError),
  ]);
  if (!ioError || !argError || rows.length !== 2 || file.content !== "before") throw Error("read");
  const stale = await vault.writeAsync("one.md", "stale", 1);
  const saved = await vault.writeAsync("one.md", "さくら", file.mtimeMs);
  if (!stale.conflict || !saved.ok) throw Error("write");
  const reads = await Promise.all(Array.from({length: 32}, () => vault.readAsync("one.md")));
  if (!reads.every(file => file.content === "さくら")) throw Error("readback");
  loaded.set("saved");
}
run();
