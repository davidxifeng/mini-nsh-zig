// Only selected files enter the VM. Neither JS options nor the returned
// metadata contain a host path or a filesystem permission.
(function (files, images, nativeFile) {
  async function pick(image, options = {}) {
    const keys = image ? ["multiple", "limit", "quality", "format", "maxDimension"] :
                         ["multiple", "limit", "maxSize", "filters"];
    if (!options || typeof options !== "object" || Object.keys(options).some(k => !keys.includes(k)))
      throw new TypeError("invalid picker options");
    const {multiple = false, limit = 100} = options;
    if (typeof multiple !== "boolean") throw new TypeError("multiple must be boolean");
    if (!Number.isInteger(limit) || limit < 1 || limit > 0xffffffff) throw new RangeError("invalid limit");
    const request = {limit: multiple ? Math.min(100, limit) : 1};
    if (image) {
      const {quality, maxDimension, format = "compatible"} = options;
      if (quality !== undefined && !(Number.isFinite(quality) && quality >= 0 && quality <= 1))
        throw new RangeError("invalid quality");
      if (maxDimension !== undefined && !(Number.isInteger(maxDimension) && maxDimension > 0 && maxDimension <= 0xffffffff))
        throw new RangeError("invalid maxDimension");
      if (format !== "compatible" && format !== "current") throw new TypeError("invalid format");
      Object.assign(request, {quality, maxDimension, format});
    } else {
      const {maxSize = Infinity, filters = []} = options;
      if (typeof maxSize !== "number" || !(maxSize >= 0)) throw new RangeError("invalid maxSize");
      request.maxSize = Math.min(512 * 1024 * 1024, Math.floor(maxSize));
      if (!Array.isArray(filters)) throw new TypeError("filters must be an array");
      request.extensions = filters.flatMap(f => {
        if (typeof f.name !== "string" || !Array.isArray(f.extensions) ||
            Object.keys(f).some(k => k !== "name" && k !== "extensions"))
          throw new TypeError("invalid file filter");
        const extensions = f.extensions.map(e => e.trim().replace(/^\*?\./, "").toLowerCase()).filter(Boolean);
        if (!extensions.length) throw new RangeError("empty filter");
        return extensions;
      });
    }
    const rows = await (image ? images : files)(JSON.stringify(request));
    return rows.map(([json, read]) => {
      const {name, type, size, modified, width, height} = JSON.parse(json);
      const file = read ? nativeFile(name, type, size, modified, read) : null;
      return image ? {file, size: {width, height}} :
        {file, name, type, size, status: file ? "read" : "tooLarge"};
    });
  }
  return pick;
})
