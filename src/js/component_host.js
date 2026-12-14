// nsh-core's HOST_PROPS. Read only keys the caller supplied. A component
// retains its own handlers for declared events and its own layout work.
const hostKeys = new Set([
  "activeStyle","hoverStyle","focusStyle","focusWithinStyle","focusVisibleStyle","disabledStyle",
  "testID","accessible","accessibilityLabel","accessibilityHint","accessibilityDescription","role",
  "accessibilityState","accessibilityValue","accessibilityElementsHidden","importantForAccessibility",
  "accessibilityLiveRegion","accessibilityActions","accessibilityLevel","accessibilityActiveDescendant",
  "accessibilityControls","accessibilityDescribedBy","focusable","onLayout","onFileDragEnter",
  "onFileDragLeave","onFileDrop","onMouseEnter","onMouseMove","onMouseLeave","onMouseUp",
  "onContextMenu","onFocusIn","onFocusOut","onAccessibilityAction","desktop","macos","ref"
]);
function hostAttributes(node,props,owned) {
  for (const key in props) {
    if (!hostKeys.has(key) || owned?.includes(key)) continue;
    forward(node,props,key);
  }
}
function forward(node, props, key) {
  const d = Object.getOwnPropertyDescriptor(props, key);
  if (!d) return;
  if (d.get && key !== "ref") bindProp(node, key, () => props[key]);
  else prop(node, key, props[key]);
}
function forwardClasses(node, props) {
  if ("classList" in props) bindProp(node,"class",() => __nsh_classes(props));
  else forward(node, props, "class" in props ? "class" : "className");
}
