import { Animated, AnimatedValue, Easing, Shader, mount, signal } from "nsh";

const source = `
struct Uniforms { red: f32, green: f32, blue: f32, }
fn shade(uv:vec2f) -> vec4f { return vec4f(uniforms.red, uniforms.green, uniforms.blue, 1.); }
`;
const progress = new AnimatedValue(0), blue = new AnimatedValue(0.25);
const red = Animated.add(progress, 0.125);
const live = signal(true);
Animated.timing(progress, {toValue:0.75, duration:200, easing:Easing.linear}).start();
mount(() => <Shader testID="sample" source={source} paused style={{width:80, height:80}}
  uniforms={live() ? {blue, green:0.125, red} : {blue:1, green:0, red:0}}
  onPress={() => live.set(!live())} />);
