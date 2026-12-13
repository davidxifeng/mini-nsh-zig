((bundle, locale, english, round, localZone) => {
  "use strict";
  const { languages = {}, zones = [] } = bundle;
  // CLDR 49 numeric systems (zero code points, as used by nsh-js).
  const systems = {
    adlm:0x1e950, ahom:0x11730, arab:0x660, arabext:0x6f0, bali:0x1b50, beng:0x9e6,
    bhks:0x11c50, brah:0x11066, cakm:0x11136, cham:0xaa50, deva:0x966, diak:0x11950,
    fullwide:0xff10, gara:0x10d40, gong:0x11da0, gonm:0x11d50, gujr:0xae6, gukh:0x16130,
    guru:0xa66, hanidec:0x3007, hmng:0x16b50, hmnp:0x1e140, java:0xa9d0, kali:0xa900,
    kawi:0x11f50, khmr:0x17e0, knda:0xce6, krai:0x16d70, lana:0x1a80, lanatham:0x1a90,
    laoo:0xed0, latn:0x30, lepc:0x1c40, limb:0x1946, mathbold:0x1d7ce, mathdbl:0x1d7d8,
    mathmono:0x1d7f6, mathsanb:0x1d7ec, mathsans:0x1d7e2, mlym:0xd66, modi:0x11650, mong:0x1810,
    mroo:0x16a60, mtei:0xabf0, mymr:0x1040, mymrepka:0x116da, mymrpao:0x116d0, mymrshan:0x1090,
    mymrtlng:0xa9f0, nagm:0x1e4f0, newa:0x11450, nkoo:0x7c0, olck:0x1c50, onao:0x1e5f1,
    orya:0xb66, osma:0x104a0, outlined:0x1ccf0, rohg:0x10d30, saur:0xa8d0, segment:0x1fbf0,
    shrd:0x111d0, sind:0x112f0, sinh:0xde6, sora:0x110f0, sund:0x1bb0, sunu:0x11bf0,
    takr:0x116c0, talu:0x19d0, tamldec:0xbe6, telu:0xc66, thai:0xe50, tibt:0xf20,
    tirh:0x114d0, tnsa:0x16ac0, tols:0x11de0, vaii:0xa620, wara:0x118e0, wcho:0x1e2f0,
  };
  const cache = new Map();
  let en;
  function canonical(tag) {
    const raw = String(tag).split(/[.@]/,1)[0].replace(/_/g,"-");
    const [language, ...parts] = raw.split("-");
    if (!/^[a-z]{2,3}$/i.test(language)) throw new RangeError("Invalid language tag " + raw);
    let name = language.toLowerCase();
    for (const part of parts) {
      if (name.length + part.length >= 15 || !/^([a-z]{2}|[a-z]{4}|\d{3})$/i.test(part)) break;
      name += "-" + (part.length === 4 ? part[0].toUpperCase()+part.slice(1).toLowerCase() : part.toUpperCase());
    }
    const opts = raw.toLowerCase().split("-u-")[1] || "";
    const system = /(?:^|-)nu-([a-z0-9]{3,8})\b/.exec(opts)?.[1];
    const calendar = /(?:^|-)ca-(gregory|buddhist)\b/.exec(opts)?.[1];
    const keys = [];
    if (calendar) keys.push("ca-"+calendar);
    if (system) keys.push("nu-"+system);
    return keys.length ? name+"-u-"+keys.join("-") : name;
  }
  function getCanonicalLocales(tags) {
    if (tags === undefined) return [];
    if (!tags || typeof tags !== "object") return [canonical(tags)];
    const result = new Set();
    const length = Math.min(64, Number(tags.length) || 0);
    for (let i=0;i<length;i++) result.add(canonical(tags[i]));
    return [...result];
  }
  function supported(tag) {
    const lang = tag.split("-",1)[0];
    return lang === "en" || Object.hasOwn(languages,lang);
  }
  function lookup(tags) {
    let tag = getCanonicalLocales(tags).find(supported);
    if (!tag) {
      tag = canonical(locale());
      if (!supported(tag)) tag = "en-US";
    }
    if (cache.has(tag)) return cache.get(tag);
    const base = tag.split("-u-")[0];
    const request = tag.split("-nu-")[1];
    const calendar = tag.split("-ca-")[1]?.split("-")[0];
    const [language, ...parts] = base.split("-");
    const region = parts.find(s=>s.length===2 || s.length===3) || "";
    const data = language === "en" ? (en ??= english()) : languages[language];
    const area = data.regions?.[region];
    const numbers = {...data.numbers, ...area?.numbers};
    const own = numbers.numberingSystem || "latn";
    const system = Object.hasOwn(systems,request) ? request : own;
    if (system !== own) {
      Object.assign(numbers,data.numberingSystems?.latn);
      if (system === "arab") Object.assign(numbers,{decimal:"٫",group:"٬",minus:"؜-",plus:"؜+",
        percent:"٪؜",exponential:"اس",currencyBefore:false,currencySpace:"\u00a0",currencyMark:"",
        currencyGroup:null,currencyDecimal:null,percentBefore:false});
      if (system === "arabext") Object.assign(numbers,{decimal:"٫",group:"٬",minus:"‎-‎",plus:"‎+‎",
        percent:numbers.percent.replace("%","٪"),exponential:"×۱۰^",currencyGroup:null,currencyDecimal:null});
      Object.assign(numbers,data.numberingSystems?.[system],area?.numberingSystems?.[system]);
    }
    const digits = system === "hanidec" ? [..."〇一二三四五六七八九"] :
      Array.from({length:10},(_,i)=>String.fromCodePoint(systems[system]+i));
    const context = {
      data, region, language, numbers, calendar, dates:{ ...data.dates, ...area?.dates },
      numberingSystem:system, locale:system === request ? tag : base,
      write:system === "latn" ? s=>s : s=>s.replace(/[0-9]/g,d=>digits[d])
    };
    if (cache.size >= 32) cache.delete(cache.keys().next().value);
    cache.set(tag, context);
    return context;
  }
  function choice(value, choices, fallback) {
    if (value === undefined) return fallback;
    const text = String(value);
    if (!choices.includes(text)) throw new RangeError("Invalid option " + text);
    return text;
  }
  function int(value, min, max, fallback) {
    if (value === undefined) return fallback;
    const number = Math.floor(Number(value));
    if (!(number >= min && number <= max)) throw new RangeError("Invalid digit count");
    return number;
  }
  const part = (type, value) => ({ type, value });
  const literal = value => part("literal", value);
  const join = parts => parts.map(p=>p.value).join("");
  const states = new WeakMap();
  class Format {
    static supportedLocalesOf(tags) { return getCanonicalLocales(tags).filter(supported); }
    resolvedOptions() { return {...states.get(this).o}; }
    constructor(tags) {
      const ctx = lookup(tags);
      states.set(this,{ctx, o:{locale:ctx.locale}});
    }
  }
  function listPair(pattern, left, right) {
    const [before, between, after] = pattern.split(/\{[01]\}/);
    if (before) left.unshift(literal(before));
    if (between) left.push(literal(between));
    left.push(right);
    if (after) left.push(literal(after));
    return left;
  }
  class ListFormat extends Format {
    constructor(tags, options={}) {
      super(tags);
      states.get(this).o.type = choice(options.type,["conjunction","disjunction","unit"],"conjunction");
      states.get(this).o.style = choice(options.style,["long","short","narrow"],"long");
    }
    formatToParts(list=[]) {
      const {o, ctx} = states.get(this);
      const pattern = ctx.data.lists[o.type][o.style];
      const items = [...list].map(s=>{
        if (typeof s !== "string") throw new TypeError("List element is not a string");
        return part("element",s);
      });
      if (items.length < 2) return items;
      if (items.length === 2) return listPair(pattern.pair,[items[0]],items[1]);
      const result = [items[0]];
      for (let i=1;i<items.length;i++)
        listPair(i===1 ? pattern.start : i===items.length-1 ? pattern.end : pattern.middle,result,items[i]);
      return result;
    }
    format(list) { return join(this.formatToParts(list)); }
  }
  function currencyDigits(code) {
    if (/^(JPY|KRW|VND|CLP|ISK|UGX|PYG|XAF|XOF|RWF|KMF|GNF|DJF|VUV|AFN|ALL|BIF|COP|HUF|IDR|IQD|IRR|KPW|LAK|LBP|MGA|MMK|SOS|SYP|UYI|XPF|YER)$/.test(code)) return 0;
    if (/^(BHD|KWD|OMR|JOD|LYD|TND)$/.test(code)) return 3;
    return code === "CLF" || code === "UYW" ? 4 : 2;
  }
  function currencySymbol(ctx, o) {
    if (o.currencyDisplay === "code" || o.currencyDisplay === "name") return o.currency;
    const value = ctx.data.currencyRegions?.[ctx.region]?.[o.currency] ?? ctx.data.currencies?.[o.currency];
    return Array.isArray(value) ? value[+(o.currencyDisplay==="narrowSymbol")] : value ?? o.currency;
  }
  function splitNumber(input) {
    if (typeof input !== "bigint" && typeof input !== "string") input = Number(input);
    let raw = String(input).trim();
    if (!raw) raw = "0";
    const negative = raw[0] === "-" || Object.is(input,-0);
    const match = /^[+-]?([0-9]*)(?:\.([0-9]*))?(?:e([+-]?\d+))?$/i.exec(raw);
    if (!match || !(match[1] || match[2])) {
      const value = Number(input);
      if (Number.isFinite(value)) return splitNumber(value);
      return {negative, special:Number.isNaN(value)?"nan":"infinity"};
    }
    const all = match[1]+(match[2] || "");
    const digits = all.replace(/^0+/,"");
    return {negative,digits:digits || "0",point:digits ?
        match[1].length + Number(match[3]||0) - (all.length-digits.length) : 1};
  }
  function spaced(parts, type, value) {
    const signs = /^[\s\u200e\u200f\u061c]+|[\s\u200e\u200f\u061c]+$/gu;
    const core = value.replace(signs,"");
    const offset = value.indexOf(core);
    if (offset) parts.push(literal(value.slice(0,offset)));
    if (core) parts.push(part(type,core));
    if (offset+core.length<value.length) parts.push(literal(value.slice(offset+core.length)));
  }
  function group(parts, text, ctx, o) {
    const n = ctx.numbers;
    const grouping = o.useGrouping;
    const min = grouping === "min2" ? 2 : grouping === "auto" ? n.minGrouping : 1;
    if (!grouping || text.length < 3+min) {
      parts.push(part("integer",ctx.write(text)));
      return;
    }
    const size = n.indian ? 2 : 3;
    const sep = o.style === "currency" ? n.currencyGroup ?? n.group : n.group;
    let start = 0;
    for (let end = (text.length - 4)%size+1;end<text.length;end+=size) {
      parts.push(part("integer",ctx.write(text.slice(start,end))),part("group",sep));
      start = end;
      if (end+3 >= text.length) break;
    }
    parts.push(part("integer",ctx.write(text.slice(start))));
  }
  class NumberFormat extends Format {
    constructor(tags, options={}) {
      super(tags);
      const o = states.get(this).o;
      o.numberingSystem = states.get(this).ctx.numberingSystem;
      o.style = choice(options.style,["decimal","currency","unit","percent"],"decimal");
      if (o.style === "currency") {
        if (options.currency === undefined) throw new TypeError("Missing currency");
        if (!/^[a-z]{3}$/i.test(options.currency)) throw new RangeError("Invalid currency");
        o.currency = String(options.currency).toUpperCase();
        o.currencyDisplay = choice(options.currencyDisplay,["code","symbol","narrowSymbol","name"],"symbol");
        o.currencySign = "standard";
      } else if (o.style === "unit") {
        if (options.unit === undefined) throw new TypeError("Missing unit");
        o.unit = String(options.unit);
        o.unitDisplay = choice(options.unitDisplay,["short","long","narrow"],"short");
        if (!Object.hasOwn(states.get(this).ctx.data.units[o.unitDisplay],o.unit))
          throw new RangeError("Invalid unit " + o.unit);
      }
      o.notation = choice(options.notation,["standard","compact","scientific","engineering"],"standard");
      if (o.notation === "compact") o.compactDisplay = choice(options.compactDisplay,["short","long"],"short");
      o.minimumIntegerDigits = int(options.minimumIntegerDigits,1,21,1);
      const defaultDigits = o.currency && o.notation === "standard" ? currencyDigits(o.currency) : 0;
      const max = int(options.maximumFractionDigits,0,100);
      o.minimumFractionDigits = int(options.minimumFractionDigits,0,100,Math.min(max??100,defaultDigits));
      o.maximumFractionDigits = max ?? Math.max(o.minimumFractionDigits,
          o.style === "percent" || o.currency ? defaultDigits : 3);
      if (o.minimumFractionDigits > o.maximumFractionDigits) throw new RangeError("Invalid fraction digits");
      if (options.minimumSignificantDigits !== undefined || options.maximumSignificantDigits !== undefined) {
        o.minimumSignificantDigits = int(options.minimumSignificantDigits,1,21,1);
        o.maximumSignificantDigits = int(options.maximumSignificantDigits,o.minimumSignificantDigits,21,21);
      }
      o.useGrouping = options.useGrouping === false ? false : options.useGrouping === true ? "always" :
        choice(options.useGrouping,["auto","always","min2"],o.notation === "compact" ? "min2" : "auto");
      o.signDisplay = choice(options.signDisplay,["auto","never","always","exceptZero","negative"],"auto");
      o.trailingZeroDisplay = choice(options.trailingZeroDisplay,["auto","stripIfInteger"],"auto");
      this.format = value => join(this.formatToParts(value));
      states.get(this).autoCompact = o.notation === "compact" && max === undefined &&
        options.minimumFractionDigits === undefined && o.maximumSignificantDigits === undefined;
    }
    formatToParts(input) {
      const {o, ctx, autoCompact} = states.get(this), n = ctx.numbers;
      const {negative, digits, point, special} = splitNumber(input);
      const parts = [];
      let zero = false, quantity;
      if (special) parts.push(part(special,special === "nan" ? n.nan || "NaN" : "∞"));
      else {
        const initial = point + (o.style === "percent" && digits !== "0" ? 2 : 0);
        let exponent = 0, suffix;
        if (o.notation === "compact") {
          const scales = o.compactDisplay==="long" && n.compactLong.length ? n.compactLong : n.compactShort;
          for (const [power,label] of scales) if (initial>power) { exponent=power; suffix=label; }
        }
        const scientific = o.notation==="scientific" || o.notation==="engineering";
        if (scientific) exponent = o.notation==="engineering" ? 3*Math.floor((initial-1)/3) : initial-1;
        if (Math.abs(initial)>10000) throw new RangeError("Invalid decimal range");
        const p = initial-exponent;
        const min = o.minimumSignificantDigits ? Math.max(0,o.minimumSignificantDigits-p) : o.minimumFractionDigits;
        let max = o.maximumSignificantDigits ? o.maximumSignificantDigits-p : o.maximumFractionDigits;
        if (autoCompact) max = Math.max(0,2-p);
        let value = round(digits, p+Math.min(0,max), min, Math.max(0,max)) + "0".repeat(Math.max(0,-max));
        if (scientific && value.split(".")[0].length>p) {
          exponent += p;
          value = round(digits,1,min,Math.max(0,max));
        }
        let [integer, fraction] = value.split(".");
        zero = !/[1-9]/.test(value);
        quantity = Number(value);
        group(parts,integer.padStart(o.minimumIntegerDigits,"0"),ctx,o);
        if (fraction && !(o.trailingZeroDisplay === "stripIfInteger" && !/[1-9]/.test(fraction)))
          parts.push(part("decimal",o.currency ? n.currencyDecimal ?? n.decimal : n.decimal),
                     part("fraction",ctx.write(fraction)));
        if (suffix) spaced(parts,"compact",suffix);
        if (scientific) {
          parts.push(part("exponentSeparator",n.exponential||"E"));
          if (exponent<0) spaced(parts,"exponentMinusSign",n.minus);
          parts.push(part("exponentInteger",ctx.write(String(Math.abs(exponent)))));
        }
      }
      const prefix = [];
      if (o.signDisplay!=="never" && (!zero || !["exceptZero","negative"].includes(o.signDisplay))) {
        if (negative) spaced(prefix,"minusSign",n.minus);
        else if (o.signDisplay==="always" || (o.signDisplay==="exceptZero" && special!=="nan"))
          spaced(prefix,"plusSign",n.plus||"+");
      }
      if (o.style==="percent") spaced(n.percentBefore?prefix:parts,"percentSign",n.percent);
      if (o.currency) {
        const symbol = currencySymbol(ctx,o);
        const space = n.currencySpace || (/[A-Za-z]$/.test(symbol) ? "\u00a0" : "");
        if (n.currencyMark) prefix.push(literal(n.currencyMark));
        if (n.currencyBefore) prefix.push(part("currency",symbol));
        if (space) (n.currencyBefore?prefix:parts).push(literal(space));
        if (!n.currencyBefore) parts.push(part("currency",symbol));
      }
      if (o.unit) {
        const unit = ctx.data.unitRegions?.[ctx.region]?.[o.unitDisplay]?.[o.unit] ??
                     ctx.data.units[o.unitDisplay][o.unit];
        const pat = quantity===1 && unit.one || unit.other;
        const [a,b] = pat.split("{0}");
        if (a) spaced(prefix,"unit",a);
        if (b) spaced(parts,"unit",b);
      }
      return prefix.length ? prefix.concat(parts) : parts;
    }
  }
  function supportedValuesOf(key) {
    if (key !== "timeZone") throw new RangeError("Invalid key");
    return zones.map(zone=>zone.name).sort();
  }
  const { DateTimeFormat, dateString } = dateFormats({
    Format, states, part, literal, join, choice, int, zones, localZone, english:()=>en ??= english()
  });
  return [
    { NumberFormat, ListFormat, DateTimeFormat, getCanonicalLocales, supportedValuesOf },
    function(tags,o) { return new NumberFormat(tags,o).format(Number.prototype.valueOf.call(this)); },
    function(tags,o) { return new NumberFormat(tags,o).format(BigInt.prototype.valueOf.call(this)); },
    dateString("all"), dateString("date"), dateString("time")
  ];
})
