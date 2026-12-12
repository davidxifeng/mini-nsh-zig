// Read both sources in one effect. Only a classList host needs this merge.
function __nsh_classes(props) {
  return __nsh_joinClasses(props.class ?? props.className, props.classList);
}

function __nsh_joinClasses(base, list) {
  let names = base ?? "";
  if (list && typeof list === "object")
    for (const name of Object.keys(list)) if (list[name]) names += " " + name;
  return names;
}

// Keep other spread getters lazy, including children and ref. The renderer
// binds this getter once, so a toggle produces one native class update.
function __nsh_classProps(props) {
  if (!props || !Object.hasOwn(props, "classList")) return props;
  const descriptors = Object.getOwnPropertyDescriptors(props);
  delete descriptors.className;
  delete descriptors.classList;
  descriptors.class = {enumerable:true, get:() => __nsh_classes(props)};
  return Object.create(null, descriptors);
}
