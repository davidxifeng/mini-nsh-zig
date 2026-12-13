import { View, signal, mount, setStyle, createView } from "nsh";
import { Toolbar } from "nsh/base";

const next = signal(false);
let reads = 0;
const layer = Object.create({opacity: 0.2});
Object.defineProperty(layer, "width", {enumerable:true, get(){ reads++; return 64; }});
Object.defineProperty(layer, "height", {value:17});
const id = createView();
const cycle: any[] = [];
cycle.push(cycle);
function rejects(value:any, kind:any) {
  try { setStyle(id,value); } catch (e) { if (e instanceof kind) return; }
  throw Error("Invalid style accepted");
}
rejects(cycle, TypeError);
rejects([new Array(1048576)], RangeError);
rejects([{get height(){ throw Error("getter"); }}], Error);

mount(() => <View>
  <View testID="row" class="h-5 opacity-50" style={[layer, null, false, [{opacity:1}, {opacity:undefined}], next() && {width:77}]}
    hoverStyle={[{opacity:1}, [false, {opacity:0.75}]]}
    onPress={() => { if (reads !== 1) throw Error("Style read more than once"); next.set(true); }} />
  <Toolbar testID="bar" style={[{height:32}, [{width:100}]]} />
</View>);
