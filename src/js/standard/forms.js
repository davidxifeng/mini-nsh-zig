(function(parse, uuid, encoder, decoder) {
  "use strict";
  const urlBlobs = new Map();
  const data = Symbol(), change = Symbol();
  const string = v => String(v).toWellFormed();

  function percentBytes(raw) {
    const bytes = encoder.encode(raw);
    let n = 0;
    for (let i=0; i<bytes.length; i++) {
      if (bytes[i] === 37 && i+2 < bytes.length) {
        const hex = String.fromCharCode(bytes[i+1],bytes[i+2]);
        if (/^[\da-f]{2}$/i.test(hex)) {
          bytes[n++] = parseInt(hex,16);
          i += 2;
          continue;
        }
      }
      bytes[n++] = bytes[i];
    }
    return bytes.subarray(0,n);
  }
  const decode = v => decoder.decode(percentBytes(v.replace(/\+/g," ")));
  const encode = v => encodeURIComponent(v).replace(/%20/g,"+").replace(/[!'()~]/g,c => "%" + c.charCodeAt(0).toString(16).toUpperCase());

  class Pairs {
    [data] = [];
    [change]() {}
    get(name) { name = string(name); return this[data].find(([key]) => key === name)?.[1] ?? null; }
    getAll(name) { name = string(name); return this[data].filter(([key]) => key === name).map(p => p[1]); }
    has(name, value) {
      name = string(name);
      return this[data].some(([k,v]) => k === name && (value === undefined || v === string(value)));
    }
    delete(name, value) {
      name = string(name);
      this[data] = this[data].filter(([k,v]) => k !== name || (value !== undefined && v !== string(value)));
      this[change]();
    }
    append(name, value) { this[data].push([string(name),value]); this[change](); }
    set(name, value) {
      name = string(name);
      const at = this[data].findIndex(([key]) => key === name);
      this[data] = this[data].filter(([key]) => key !== name);
      this[data].splice(at < 0 ? this[data].length : at,0,[name,value]);
      this[change]();
    }
    *entries() { for (let i=0;i<this[data].length;i++) yield [...this[data][i]]; }
    *keys() { for (const [key] of this) yield key; }
    *values() { for (const [,value] of this) yield value; }
    [Symbol.iterator]() { return this.entries(); }
    forEach(fn, receiver) { for (const [key,value] of this) fn.call(receiver,value,key,this); }
  }

  class URLSearchParams extends Pairs {
    constructor(init="") {
      super();
      if (typeof init === "object" && init !== null) {
        for (const pair of init[Symbol.iterator] ? init : Object.entries(init)) {
          if (pair.length !== 2) throw TypeError("expected pair");
          this.append(pair[0],pair[1]);
        }
      } else {
        for (const item of string(init).replace(/^\?/,"").split("&")) {
          if (!item) continue;
          const i = item.indexOf("=");
          this.append(decode(i < 0 ? item : item.slice(0,i)),i < 0 ? "" : decode(item.slice(i+1)));
        }
      }
    }
    get size() { return this[data].length; }
    append(k,v) { super.append(k,string(v)); }
    set(k,v) { super.set(k,string(v)); }
    sort() { this[data].sort(([a],[b]) => a < b ? -1 : a > b ? 1 : 0); this[change](); }
    toString() { return this[data].map(([k,v]) => encode(k)+"="+encode(v)).join("&"); }
  }

  const ports = {http:"80",https:"443",ws:"80",wss:"443",ftp:"21"};
  class URL {
    #parts; #params;
    constructor(input,base) {
      this.#assign(parse(string(input),base === undefined ? undefined : string(base)));
    }
    #assign(parts) {
      this.#parts = parts;
      if (ports[parts[0]] === parts[4]) parts[4] = "";
      if (parts[3] && !parts[5]) parts[5] = "/";
      if (this.#params) this.#params[data] = new URLSearchParams(this.search)[data];
    }
    static parse(input,base) { try { return new URL(input,base); } catch { return null; } }
    static canParse(input,base) { return URL.parse(input,base) !== null; }
    static createObjectURL(blob) {
      if (!(blob instanceof Blob)) throw TypeError("expected Blob");
      const url = "blob:null/" + uuid();
      urlBlobs.set(url,blob);
      return url;
    }
    static revokeObjectURL(url) { urlBlobs.delete(string(url)); }
    get href() {
      const auth = this.username || this.password ? this.username+(this.password ? ":"+this.password : "")+"@" : "";
      const root = this.hostname || this.protocol === "file:" ? "//"+auth+this.host : "";
      return this.protocol+root+this.pathname+(this.#parts[6] === null ? "" : "?"+this.#parts[6])+
             (this.#parts[7] === null ? "" : "#"+this.#parts[7]);
    }
    set href(v) { this.#assign(parse(string(v))); }
    get origin() { return Object.hasOwn(ports,this.#parts[0]) ? this.protocol+"//"+this.host : "null"; }
    get protocol() { return this.#parts[0]+":"; }
    set protocol(v) {
      const scheme = string(v).replace(/:$/,"").toLowerCase();
      if (/^[a-z][a-z0-9+.-]*$/.test(scheme)) {
        this.#parts[0] = scheme;
        this.port = this.port;
      }
    }
    get username() { return this.#parts[1]; }
    set username(v) { this.#parts[1] = encodeURIComponent(string(v)); }
    get password() { return this.#parts[2]; }
    set password(v) { this.#parts[2] = encodeURIComponent(string(v)); }
    get host() { return this.hostname + (this.port ? ":"+this.port : ""); }
    set host(v) {
      const next = URL.parse(this.protocol+"//"+v+"/");
      if (next?.hostname) { this.#parts[3] = next.hostname; this.port = next.port; }
    }
    get hostname() { return this.#parts[3]; }
    set hostname(v) {
      const next = URL.parse(this.protocol+"//"+v+"/");
      if (next?.hostname && !next.port) this.#parts[3] = next.hostname;
    }
    get port() { return this.#parts[4]; }
    set port(v) {
      v = string(v);
      if (v === "" || v === ports[this.#parts[0]]) this.#parts[4] = "";
      else if (/^\d+$/.test(v) && +v <= 65535) this.#parts[4] = String(+v);
    }
    get pathname() { return this.#parts[5]; }
    set pathname(v) {
      const path = string(v).replace(/\?/g,"%3F").replace(/#/g,"%23");
      this.#parts[5] = parse("https://local/"+path.replace(/^\//,""))[5];
    }
    get search() { return this.#parts[6] ? "?"+this.#parts[6] : ""; }
    set search(v) {
      v = string(v);
      this.#parts[6] = v === "" ? null : parse("https://local/?"+v.replace(/^\?/,"").replace(/#/g,"%23"))[6];
      if (this.#params) this.#params[data] = new URLSearchParams(this.search)[data];
    }
    get hash() { return this.#parts[7] ? "#"+this.#parts[7] : ""; }
    set hash(v) { v = string(v); this.#parts[7] = v === "" ? null : parse("https://local/#"+v.replace(/^#/,""))[7]; }
    get searchParams() {
      if (!this.#params) {
        this.#params = new URLSearchParams(this.search);
        this.#params[change] = () => { this.#parts[6] = this.#params.toString() || null; };
      }
      return this.#params;
    }
    toString() { return this.href; }
    toJSON() { return this.href; }
  }

  function file(value, name) {
    if (!(value instanceof Blob)) {
      if (name !== undefined) throw TypeError("expected Blob");
      return string(value);
    }
    if (value instanceof File && name === undefined) return value;
    return new File([value], name === undefined ? "blob" : string(name), {type:value.type,lastModified:value.lastModified});
  }
  class FormData extends Pairs {
    append(key,value,name) { super.append(key,file(value,name)); }
    set(key,value,name) { super.set(key,file(value,name)); }
  }
  function multipart(form) {
    const boundary = "----nsh-"+uuid(), parts = [];
    const quote = s => s.replace(/\r/g,"%0D").replace(/\n/g,"%0A").replace(/"/g,"%22");
    for (const [key,value] of form) {
      let head = "--"+boundary+'\r\nContent-Disposition: form-data; name="'+quote(key)+'"';
      if (value instanceof File) {
        head += '; filename="'+quote(value.name)+'"\r\nContent-Type: '+(value.type || "application/octet-stream");
      }
      parts.push(head+"\r\n\r\n",typeof value === "string" ? value.replace(/\r\n|\r|\n/g,"\r\n") : value,"\r\n");
    }
    parts.push("--"+boundary+"--\r\n");
    return {blob:new Blob(parts),type:"multipart/form-data; boundary="+boundary};
  }
  function parseForm(type,bytes) {
    const result = new FormData();
    if (/^application\/x-www-form-urlencoded\b/i.test(type)) {
      for (const [key,value] of new URLSearchParams(decoder.decode(bytes))) result.append(key,value);
      return result;
    }
    const match = /^multipart\/form-data\s*;.*?\bboundary=(?:"([^"]+)"|([^;\s]+))/i.exec(type);
    if (!match) throw TypeError("invalid form content type");
    const marker = encoder.encode("\r\n--"+(match[1] || match[2])), separator = encoder.encode("\r\n\r\n");
    function find(pattern,start) {
      for (let i = start; (i = bytes.indexOf(pattern[0],i)) >= 0; i++) {
        if (pattern.every((b,k) => bytes[i+k] === b)) return i;
      }
      throw TypeError("incomplete multipart body");
    }
    let pos = find(marker.subarray(2),0) + marker.length - 2;
    while (bytes[pos] !== 45 || bytes[pos+1] !== 45) {
      const split = find(separator,pos);
      const head = decoder.decode(bytes.subarray(pos,split));
      const name = /\bname="([^"]*)"/i.exec(head)?.[1];
      const filename = /\bfilename="([^"]*)"/i.exec(head)?.[1];
      if (name === undefined) throw TypeError("missing form name");
      const start = split+separator.length, end = find(marker,start);
      const content = bytes.subarray(start,end);
      if (filename === undefined) result.append(name,decoder.decode(content));
      else result.append(name,new File([content],filename,{type:/content-type:\s*([^\r\n]+)/i.exec(head)?.[1]}));
      pos = end + marker.length;
    }
    return result;
  }
  return {FormData, URL, URLSearchParams, multipart, parseForm, percentBytes, urlBlobs};
})
