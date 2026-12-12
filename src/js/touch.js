((identifier, target, pageX, pageY, locationX, locationY, timestamp, lifted, mods, coalesced) => {
  const modifiers = {control: !!(mods & 1), alt: !!(mods & 2), shift: !!(mods & 4),
    platform: !!(mods & 8), altGraph: false};
  if (coalesced === null) return {
    position: {x:locationX,y:locationY}, pagePosition: {x:pageX,y:pageY}, pointerType:"mouse", modifiers
  };
  const point = {identifier, target, pageX, pageY, locationX, locationY, timestamp,
    pointerType: "mouse", pressure: lifted ? 0 : 0.5, tiltX: 0, tiltY: 0,
    eraser: false, barrel: false, coalesced};
  return {
    ...point, touches: lifted ? [] : [point], changedTouches: [point],
    modifiers,
    get nativeEvent() { return this; },
    stopPropagation() { this.cancelBubble = true; }
  };
})
