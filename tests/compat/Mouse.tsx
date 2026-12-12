import { mount, signal, Text, View } from "nsh";
import type { MouseEvent } from "nsh";

const log = signal("");
const note = (name: string) => log.set(log() + name + "|");
const move = (e: MouseEvent) => note("move " + e.position.x + "," + e.position.y + " " +
  e.pagePosition.x + "," + e.pagePosition.y + " " + e.pressedButton + " " + e.pressure);

mount(() => <View style={{padding:10}}>
  <View testID="outer" style={{height:100,padding:8}} onMouseEnter={() => note("outer in")}
    onMouseLeave={() => note("outer out")} onMouseMove={e => note("outer " + e.position.x)}
    onMouseUp={e => note("up " + e.button + " " + e.pressedButton)}>
    <View testID="inner" style={{height:40}} onMouseEnter={() => note("in")}
      onMouseMove={move} onMouseLeave={e => note("out " + e.position.y)}
      onMouseUp={() => note("up")} onTouchStart={() => note("start")} onTouchEnd={() => note("end")}>
      <Text>target</Text>
    </View>
    <View style={{height:30,pointerEvents:"none"}} onMouseEnter={() => note("ignored")}/>
  </View>
  <Text>{log()}</Text>
</View>);
