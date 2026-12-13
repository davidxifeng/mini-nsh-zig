(function(info, fileOp, complete, progress, readBytes) {
  "use strict";
  // Only in-flight reads live in JS. Consumers share one request and a
  // single native cache entry. Dropping the last view can abort a fetch,
  // but never cancels an explicit prefetch or another mounted view.
  const pending = new Map(), views = new Map();
  async function load(url, signal, job) {
    let data;
    if (/^(https?:|blob:|data:)/i.test(url)) {
      const response = await fetch(url, {signal});
      if (!response.ok) throw Error("Image request failed: " + response.status);
      if (job.controller) {
        const total = Number(response.headers.get("content-length")) || 0;
        let last = -Infinity;
        data = await readBytes(response, loaded => {
          if (!job.listeners?.size) return;
          const now = performance.now();
          if (now - last < 100) return;
          last = now;
          for (const id of job.listeners) progress(id,loaded,total);
        });
      } else data = await response.bytes();
    } else {
      const path = url.startsWith("file://") ? decodeURIComponent(new URL(url).pathname) : url;
      data = await fileOp(0, path, undefined, 0);
    }
    signal?.throwIfAborted();
    const size = info(url, data);
    if (!size) throw Error("Invalid image: " + url);
    return {data,size};
  }
  function acquire(url) {
    let job = pending.get(url);
    if (!job) {
      const controller = /^https?:/i.test(url) ? new AbortController() : null;
      job = {controller, count:0, url};
      pending.set(url,job);
      job.result = load(url,controller?.signal,job).finally(() => {
        if (pending.get(url) === job) pending.delete(url);
      });
    }
    ++job.count;
    return job;
  }
  function release(job) {
    if (--job.count || pending.get(job.url) !== job) return;
    pending.delete(job.url);
    job.controller?.abort();
  }
  async function query(src, prefetch) {
    const url = typeof src === "string" ? src : src?.url;
    if (typeof url !== "string" || !url) throw TypeError("Expected an image URL or asset");
    let size = info(url);
    if (!size) {
      if (url.startsWith("asset:/")) throw Error("Invalid bundled image: " + url);
      const job = acquire(url);
      try { size = (await job.result).size; }
      catch (e) {
        if (e.code === "ERR_ACCESS_DENIED")
          throw Object.assign(Error(e.message), {code:e.code, permission:e.permission, resource:url});
        throw e;
      } finally { release(job); }
    }
    if (!prefetch) return {width:size.width, height:size.height};
  }
  function drop(key) {
    const old = views.get(key);
    if (old) {
      views.delete(key);
      if (!(key % 2)) old.job.listeners?.delete(key / 2);
      release(old.job);
    }
  }
  query.remove = id => { drop(2*id); drop(2*id+1); };
  query.read = (id, preview, revision, url, observe) => {
    const key = 2*id + Number(preview);
    if (views.get(key)?.revision === revision) return;
    drop(key);
    if (!url) return;
    const view = {job:acquire(url), revision};
    views.set(key,view);
    if (observe) (view.job.listeners ??= new Set()).add(id);
    function done(result, denied) {
      if (views.get(key) !== view) return;
      drop(key);
      complete(id,preview,revision,denied,result?.data,result?.size.width,result?.size.height);
    }
    view.job.result.then(result => done(result,false),e => done(null,e?.code === "ERR_ACCESS_DENIED"));
  };
  return query;
})
