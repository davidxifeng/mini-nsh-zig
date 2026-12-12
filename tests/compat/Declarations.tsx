import { Text, mount } from "nsh";

export declare const external: { value: number };
declare function lookup(s: string): number;
declare class Ambient { read(): string; }
export function show(n: number): string;
export function show(n: string): string;
export function show(n: number | string): string
{
  return String(n);
}

class Base<T> {
  readonly suffix = show("!");
  constructor(public readonly title: T, private n: number = 4) {}
  label() { return this.title + show(this.n) + this.suffix; }
}
export class Count extends Base<string> {
  constructor(value: number);
  constructor(public value: number, protected step = 2) {
    const prefix: string = "Count ";
    super(prefix);
    this.value += this.step;
  }
  read() { return this.label() + "/" + show(this.value); }
}

mount(() => <Text>{new Count(3).read()}</Text>);
