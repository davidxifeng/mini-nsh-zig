import path, { basename, dirname, normalize, relative, resolve } from "path";
import os, { homedir, arch } from "os";
import process, { dataDir } from "process";
import { Text, mount } from "nsh";

const snapshot = process.env;
if (snapshot.MINI_NSH_TEST_ENV !== "allowed" || "HOME" in snapshot || "MINI_NSH_HIDDEN" in snapshot)
  throw Error("environment grant");
snapshot.MINI_NSH_TEST_ENV = "mutated";
if (process.env.MINI_NSH_TEST_ENV !== "allowed" || process !== globalThis.process) throw Error("process global");
const file = path.join(homedir(), "Documents", ".", "old", "..", "さくら.md");
const parsed = path.parse(file);
if (os.platform() !== "macos" || arch() !== process.arch || dataDir !== process.dataDir ||
    basename(file, ".md") !== "さくら" || parsed.ext !== ".md" || path.format(parsed) !== file ||
    relative(dirname(file), "/test/photos") !== "../../photos" ||
    normalize("a//b/../../") !== "./" || path.extname(".profile") !== "" ||
    resolve("a", "/b/c", "../d/") !== "/b/d" || resolve("draft") !== "/test/data/draft")
  throw Error("POSIX paths");
mount(() => <Text>{file}:{process.platform}</Text>);
