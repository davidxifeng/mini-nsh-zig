// Conditional spans own their effects just like other dynamic children.
// A logical group keeps its place in the line without a native anchor.
function __nsh_inline(read) {
  const group = __rt.element("span");
  function child(value) {
    if (value == null || typeof value === "boolean") return null;
    if (Array.isArray(value)) return value.map(child);
    if (typeof value === "object") return value.span;
    const leaf = __rt.element("span");
    __rt.setText(leaf,String(value));
    return leaf;
  }
  __rt.child(group, () => child(read()), true);
  return group;
}
