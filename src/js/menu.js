// Decode once per publication. AppKit receives compact key equivalents
// and numeric tags. Closures and their captured state stay on the VM thread.
const shortcuts = {
  about:null, hide:"mod+h", hideOthers:"mod+alt+h", showAll:null, quit:"mod+q",
  undo:"mod+z", redo:"mod+shift+z", cut:"mod+x", copy:"mod+c", paste:"mod+v",
  selectAll:"mod+a", minimize:"mod+m", zoom:null, toggleFullScreen:"mod+ctrl+f", close:"mod+w"
};
function imageURL(icon) {
  if (icon == null) return undefined;
  const url = typeof icon === "string" ? icon : icon.url;
  if (typeof url !== "string") throw TypeError("expected an image URL or asset");
  return url;
}
function decodeMenu(items, button=false) {
  const actions = [null];
  let remaining = 65536;
  function walk(list,depth,blocked) {
    if (!Array.isArray(list)) throw TypeError("a menu is an array of items");
    if (depth > 64 || (remaining -= list.length) < 0) throw RangeError("menu too large or nested too deeply");
    const rows = [];
    function separate() {
      if (rows.length && !rows[rows.length-1].separator) rows.push({separator:true});
    }
    for (const item of list) {
      if (!item) continue;
      if (typeof item !== "object") throw TypeError("a menu item is an object");
      if (!button && item.type === "separator") { separate(); continue; }
      const label = item.label;
      const role = button ? undefined : item.role;
      const submenu = button ? item.items?.length ? item.items : undefined : item.submenu;
      const disabled = blocked || !!item.disabled;
      if (label != null && typeof label !== "string") throw TypeError("invalid menu label");
      const row = {label,disabled};
      if (!button) {
        row.icon = imageURL(item.icon);
        if (typeof item.symbol === "string") row.symbol = item.symbol;
      }
      if (submenu != null) {
        if (label == null) throw TypeError("a submenu needs a label");
        row.children = walk(submenu,depth+1,button && item.inline ? blocked : disabled);
        if (item.inline) {
          separate();
          for (const child of row.children) rows.push(child);
          separate();
          continue;
        }
      } else if (button) {
        if (typeof label !== "string" || typeof item.id !== "string") throw TypeError("expected menu item label and id");
        row.checked = !!item.checked;
        if (typeof item.subtitle === "string") row.subtitle = item.subtitle;
        if (!disabled) row.tag = actions.push(item.id)-1;
      } else {
        if (role != null && (typeof role !== "string" || !Object.hasOwn(shortcuts,role)))
          throw TypeError("unknown menu role " + role);
        if (role == null && label == null) throw TypeError("a menu item needs a label or role");
        const when = item.when ?? "always";
        if (!["auto","always","notEditing"].includes(when)) throw TypeError("invalid menu shortcut condition");
        const shortcut = item.shortcut ?? (role && shortcuts[role]);
        if (shortcut != null) {
          const bits = menuStroke(shortcut);
          row.stroke = bits & 65535;
          row.skipEditing = when === "notEditing" || (when === "auto" && !!(bits & 65536));
        }
        row.role = role ?? undefined;
        row.checked = !!item.checked;
        const fn = item.onSelect;
        if (!role && !disabled && typeof fn === "function") row.tag = actions.push(fn)-1;
      }
      rows.push(row);
    }
    if (rows[rows.length-1]?.separator) rows.pop();
    return rows;
  }
  return {rows:walk(items,0,false),actions};
}
