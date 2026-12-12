((identifier, target, pageX, pageY, locationX, locationY, timestamp, lifted, mods, coalesced) => {
  const point = {identifier, target, pageX, pageY, locationX, locationY, timestamp,
    pointerType: "mouse", pressure: lifted ? 0 : 0.5, tiltX: 0, tiltY: 0,
    eraser: false, barrel: false, coalesced};
  return {
    ...point, touches: lifted ? [] : [point], changedTouches: [point],
    modifiers: {control: !!(mods & 1), alt: !!(mods & 2), shift: !!(mods & 4),
      platform: !!(mods & 8), altGraph: false},
    get nativeEvent() { return this; },
    stopPropagation() { this.cancelBubble = true; }
  };
})
