import { computed, locale, signal } from "nsh";
import { i18nData, preferredLanguages, showLocale } from "nsh:rt";

const tables = new Map();
const version = signal(0);
let names = [], revision = 0;

function entries(value) {
  if (!value || typeof value !== "object" || Array.isArray(value))
    throw new TypeError("addTranslations: expected a translation map");
  return Object.entries(value);
}

export function addTranslations(translations) {
  // Check the complete batch, including getters, before publishing any change.
  const changes = entries(translations).map(([tag, table]) => {
    const rows = entries(table);
    for (const [, text] of rows)
      if (typeof text !== "string") throw new TypeError("addTranslations: expected string translation values");
    return [tag, rows];
  });
  for (const [tag, rows] of changes) {
    let table = tables.get(tag);
    if (!table) tables.set(tag, table = new Map());
    for (const [key, text] of rows) table.set(key, text);
  }
  names = Array.from(tables.keys()).sort();
  version.set(++revision);
}

export function availableLocales() {
  version();
  return names.slice();
}

export function setLocale(value) {
  if (value == null) return showLocale("");
  const [language, ...parts] = String(value).split(/[@.]/, 1)[0].split(/[-_]/);
  if (!/^[a-z]{2,3}$/i.test(language))
    throw new RangeError("setLocale: expected a BCP 47 language tag or null");
  let tag = language.toLowerCase();
  for (const part of parts) {
    if (tag.length + part.length >= 15 || !/^([a-z]{2}|[a-z]{4}|\d{3})$/i.test(part)) break;
    tag += "-" + (part.length === 4 ? part[0].toUpperCase() + part.slice(1).toLowerCase() : part.toUpperCase());
  }
  showLocale(tag);
}

const shown = computed(() => {
  version();
  const current = locale();
  for (const language of preferredLanguages()) {
    let tag = language;
    for (;;) {
      if (tables.has(tag)) return language;
      const at = tag.lastIndexOf("-");
      if (at === -1) break;
      tag = tag.slice(0, at);
    }
  }
  return current;
});

export function t(key, options) {
  version();
  key = String(key);
  const tag = options && Object.hasOwn(options, "locale") ? String(options.locale) : shown();
  let subtag = tag, text;
  while ((text = tables.get(subtag)?.get(key)) === undefined) {
    const at = subtag.lastIndexOf("-");
    if (at === -1) {
      text = tables.get("en")?.get(key);
      break;
    }
    subtag = subtag.slice(0, at);
  }
  if (text === undefined) return tag + "." + key;
  if (!options || !text.includes("%{")) return text;
  return text.replace(/%\{([^}]+)\}/g, (all, name) =>
    name !== "locale" && Object.hasOwn(options, name) ? String(options[name]) : all);
}

const bundled = i18nData().translations;
if (bundled) addTranslations(bundled);
