((identifier, target, pageX, pageY, locationX, locationY, timestamp, lifted, mods, coalesced, finger, pressed, released, dx, dy, lines) => {
  const modifiers = {control: !!(mods & 1), alt: !!(mods & 2), shift: !!(mods & 4),
    platform: !!(mods & 8), altGraph: false};
  // Wheel packets carry the line flag and the two raw, unscaled deltas.
  if (lines !== undefined) return {
    position:{x:locationX,y:locationY}, pagePosition:{x:pageX,y:pageY}, modifiers,
    delta:{x:dx,y:dy}, deltaMode:lines ? "lines" : "points"
  };
  if (pressed !== undefined) {
    const button = i => i === 1 ? "left" : i === 2 ? "right" : i === 3 ? "middle" : i === 4 ? "back" : i === 5 ? "forward" : null;
    return {position:{x:locationX,y:locationY}, pagePosition:{x:pageX,y:pageY}, modifiers,
      pointerType:"mouse", pressure:pressed ? 0.5 : 0, tiltX:0, tiltY:0,
      pressedButton:button(pressed), button:button(released)};
  }
  if (coalesced === null) return {
    position: {x:locationX,y:locationY}, pagePosition: {x:pageX,y:pageY}, pointerType:identifier === null ? null : "mouse", modifiers
  };
  const point = {identifier, target, pageX, pageY, locationX, locationY, timestamp,
    pointerType: finger ? "touch" : "mouse", pressure: lifted ? 0 : 0.5, tiltX: 0, tiltY: 0,
    eraser: false, barrel: false, coalesced};
  return {
    ...point, touches: lifted ? [] : [point], changedTouches: [point],
    modifiers,
    get nativeEvent() { return this; },
    stopPropagation() { this.cancelBubble = true; }
  };
})
