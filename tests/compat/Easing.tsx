import { Easing as E, mount, Text } from "nsh";
function check(e: E, values: number[]) {
  const samples = E.sample(e, values.length);
  if (samples.length !== values.length || samples.some((s,i) => Math.abs(s - values[i]) > 0.00001))
    throw Error("unexpected samples " + samples.join(","));
}
check(E.inOut(E.quad), [0, 0.125, 0.5, 0.875, 1]);
check(E.out(E.cubic), [0, 0.875, 1]);
check(E.steps(4), [0, 0.25, 0.5, 0.75, 1]);
check(E.steps(2, "jump-both"), [1/3, 2/3, 1]);
check(E.out(E.bezier(0.42, 0, 1, 1)), [0, 0.684643, 1]);
check(E.poly(4), [0, 0.0625, 1]);
check(E.inOut(E.sin), [0, 0.5, 1]);
check(E.linear, []);
check(E.back(), [0]);
if (E.sample("ease", 10000).length !== 3600) throw Error("sample limit");
mount(() => <Text>Easing passed</Text>);
