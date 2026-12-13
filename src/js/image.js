(function(info, fileOp) {
  "use strict";
  // Only share in-flight requests. The engine owns the bounded byte cache.
  const pending = new Map();
  async function load(url) {
    try {
      let data;
      if (/^(https?:|blob:|data:)/i.test(url)) {
        const response = await fetch(url);
        if (!response.ok) throw Error("Image request failed: " + response.status);
        data = await response.bytes();
      } else {
        const path = url.startsWith("file://") ? decodeURIComponent(new URL(url).pathname) : url;
        data = await fileOp(0, path, undefined, 0);
      }
      const size = info(url, data);
      if (!size) throw Error("Invalid image: " + url);
      return size;
    } catch (e) {
      if (e.code === "ERR_ACCESS_DENIED")
        throw Object.assign(Error(e.message), {code:e.code, permission:e.permission, resource:url});
      throw e;
    }
  }
  return async function(src, prefetch) {
    const url = typeof src === "string" ? src : src?.url;
    if (typeof url !== "string" || !url) throw TypeError("Expected an image URL or asset");
    let size = info(url);
    if (!size) {
      if (url.startsWith("asset:/")) throw Error("Invalid bundled image: " + url);
      let job = pending.get(url);
      if (!job) {
        job = load(url).finally(() => pending.delete(url));
        pending.set(url, job);
      }
      size = await job;
    }
    if (!prefetch) return {width:size.width, height:size.height};
  };
})
