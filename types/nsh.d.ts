// Generated with zig build types from src/js/api.zig and src/js/types.d.ts.in.
declare function Each<T>(props: {
  of: readonly T[] | null | undefined;
  key?: "index" | ((item: T, index: number) => unknown);
  children: (item: () => T, index: () => number) => import("nsh").JSX.Element;
}): import("nsh").JSX.Element;
declare function If<T>(props: import("nsh").IfProps<T>): import("nsh").JSX.Element;
declare function setTimeout(handler: (...args: any[]) => void, timeout?: number, ...args: any[]): number;
declare function setInterval(handler: (...args: any[]) => void, timeout?: number, ...args: any[]): number;
declare function clearTimeout(id: number | undefined): void;
declare function clearInterval(id: number | undefined): void;
interface ImportMeta { url:string; }
interface Console {
  log(...values: unknown[]): void;
  info(...values: unknown[]): void;
  debug(...values: unknown[]): void;
  warn(...values: unknown[]): void;
  error(...values: unknown[]): void;
}
declare module "console" { export default console; }
declare var console: Console;
declare function queueMicrotask(callback: () => void): void;
declare function requestAnimationFrame(callback: (time: number) => void): number;
declare function cancelAnimationFrame(id: number | undefined): void;
/** macOS HTTP transport and bundled assets. Match existing DOM declarations
 * when applications type-check with lib.dom as well as the NSH types. */
interface URLSearchParams {
  readonly size: number;
  append(name: string, value: string): void;
  delete(name: string, value?: string): void;
  get(name: string): string | null;
  getAll(name: string): string[];
  has(name: string, value?: string): boolean;
  set(name: string, value: string): void;
  sort(): void;
  entries(): IterableIterator<[string,string]>;
  keys(): IterableIterator<string>;
  values(): IterableIterator<string>;
  [Symbol.iterator](): IterableIterator<[string,string]>;
  forEach(fn: (value: string, name: string, params: URLSearchParams) => void, receiver?: any): void;
  toString(): string;
}
declare var URLSearchParams: typeof globalThis extends {onmessage: any; URLSearchParams: infer T} ? T : {
  prototype: URLSearchParams;
  new(init?: string | Record<string,string> | [string,string][] | URLSearchParams): URLSearchParams;
};
interface URL {
  href: string; protocol: string; username: string; password: string; host: string;
  hostname: string; port: string; pathname: string; search: string; hash: string;
  readonly origin: string;
  readonly searchParams: URLSearchParams;
  toJSON(): string;
  toString(): string;
}
declare var URL: typeof globalThis extends {onmessage: any; URL: infer T} ? T : {
  prototype: URL;
  new(input: string | URL, base?: string | URL): URL;
  canParse(input: string | URL, base?: string | URL): boolean;
  parse(input: string | URL, base?: string | URL): URL | null;
  createObjectURL(blob: Blob): string;
  revokeObjectURL(url: string): void;
};
interface FormData {
  append(name: string, value: string | Blob): void;
  append(name: string, value: Blob, filename?: string): void;
  delete(name: string): void;
  get(name: string): string | File | null;
  getAll(name: string): (string | File)[];
  has(name: string): boolean;
  set(name: string, value: string | Blob): void;
  set(name: string, value: Blob, filename?: string): void;
  entries(): IterableIterator<[string,string | File]>;
  keys(): IterableIterator<string>;
  values(): IterableIterator<string | File>;
  [Symbol.iterator](): IterableIterator<[string,string | File]>;
  forEach(fn: (value: string | File, name: string, form: FormData) => void, receiver?: any): void;
}
declare var FormData: typeof globalThis extends {onmessage: any; FormData: infer T} ? T : {prototype: FormData; new(): FormData};
interface NshStreamStrategy<R> { highWaterMark?:number; size?:(value:R) => number }
interface CountQueuingStrategy { readonly highWaterMark:number; readonly size:(chunk:any) => number }
interface ByteLengthQueuingStrategy { readonly highWaterMark:number; readonly size:(chunk:ArrayBufferView) => number }
interface ReadableStreamDefaultController<R = any> {
  readonly desiredSize: number | null;
  enqueue(chunk?: R): void;
  close(): void;
  error(reason?: unknown): void;
}
interface ReadableByteStreamController {
  readonly desiredSize: number | null;
  readonly byobRequest: ReadableStreamBYOBRequest | null;
  enqueue(chunk: ArrayBufferView<ArrayBuffer>): void;
  close(): void;
  error(reason?: unknown): void;
}
interface ReadableStreamBYOBRequest {
  readonly view: ArrayBufferView<ArrayBuffer> | null;
  respond(bytesWritten: number): void;
  respondWithNewView(view: ArrayBufferView<ArrayBuffer>): void;
}
interface ReadableStreamBYOBReader {
  readonly closed: Promise<void>;
  cancel(reason?:any): Promise<void>;
  read<T extends ArrayBufferView>(view:T, options?:{min?:number}): Promise<{done:false;value:T}|{done:true;value?:T}>;
  releaseLock(): void;
}
interface NshStreamSource<C> {
  start?(controller: C): void | Promise<void>;
  pull?(controller: C): void | Promise<void>;
  cancel?(reason?: any): void | Promise<void>;
}
declare var ReadableStream: typeof globalThis extends {onmessage: any; ReadableStream: infer T} ? T : {
  prototype: ReadableStream;
  new(source: NshStreamSource<ReadableByteStreamController> & {type:"bytes"; autoAllocateChunkSize?:number},
      strategy?:{highWaterMark?:number}): ReadableStream<Uint8Array<ArrayBuffer>>;
  new<R=any>(source?: NshStreamSource<ReadableStreamDefaultController<R>>, strategy?:NshStreamStrategy<R>): ReadableStream<R>;
  from<R>(input:AsyncIterable<R>):ReadableStream<R>;
  from<R>(input:Iterable<R>):ReadableStream<Awaited<R>>;
  from<R>(input:Iterable<R>|AsyncIterable<R>):ReadableStream<R|Awaited<R>>;
};
declare var ReadableStreamDefaultController: typeof globalThis extends {onmessage:any; ReadableStreamDefaultController:infer T} ? T : {prototype:ReadableStreamDefaultController; new(token:never):ReadableStreamDefaultController};
declare var ReadableStreamBYOBRequest: typeof globalThis extends {onmessage:any; ReadableStreamBYOBRequest:infer T} ? T : {prototype:ReadableStreamBYOBRequest; new(token:never):ReadableStreamBYOBRequest};
declare var ReadableByteStreamController: typeof globalThis extends {onmessage:any; ReadableByteStreamController:infer T} ? T : {prototype:ReadableByteStreamController; new(token:never):ReadableByteStreamController};
declare var ReadableStreamDefaultReader: typeof globalThis extends {onmessage:any; ReadableStreamDefaultReader:infer T} ? T : {prototype:ReadableStreamDefaultReader; new<R>(stream:ReadableStream<R>):ReadableStreamDefaultReader<R>};
declare var ReadableStreamBYOBReader: typeof globalThis extends {onmessage:any; ReadableStreamBYOBReader:infer T} ? T : {prototype:ReadableStreamBYOBReader; new(stream:ReadableStream<Uint8Array>):ReadableStreamBYOBReader};
declare var CountQueuingStrategy: typeof globalThis extends {onmessage:any; CountQueuingStrategy:infer T} ? T : {prototype:CountQueuingStrategy; new(init:{highWaterMark:number}):CountQueuingStrategy};
declare var ByteLengthQueuingStrategy: typeof globalThis extends {onmessage:any; ByteLengthQueuingStrategy:infer T} ? T : {prototype:ByteLengthQueuingStrategy; new(init:{highWaterMark:number}):ByteLengthQueuingStrategy};
interface WritableStreamDefaultController {
  readonly signal: AbortSignal;
  error(reason?:unknown): void;
}
interface WritableStreamDefaultWriter<W = any> {
  readonly desiredSize:number|null;
  readonly ready:Promise<void>;
  readonly closed:Promise<void>;
  abort(reason?:unknown):Promise<void>;
  close():Promise<void>;
  write(chunk?:W):Promise<void>;
  releaseLock():void;
}
interface WritableStream<W = any> {
  readonly locked:boolean;
  getWriter():WritableStreamDefaultWriter<W>;
  abort(reason?:unknown):Promise<void>;
  close():Promise<void>;
}
interface NshStreamSink<W> {
  start?(controller:WritableStreamDefaultController):void|Promise<void>;
  write?(chunk:W,controller:WritableStreamDefaultController):void|Promise<void>;
  close?():void|Promise<void>;
  abort?(reason?:any):void|Promise<void>;
}
declare var WritableStreamDefaultController: typeof globalThis extends {onmessage:any; WritableStreamDefaultController:infer T} ? T : {prototype:WritableStreamDefaultController; new(token:never):WritableStreamDefaultController};
declare var WritableStreamDefaultWriter: typeof globalThis extends {onmessage:any; WritableStreamDefaultWriter:infer T} ? T : {prototype:WritableStreamDefaultWriter; new<W>(stream:WritableStream<W>):WritableStreamDefaultWriter<W>};
declare var WritableStream: typeof globalThis extends {onmessage:any; WritableStream:infer T} ? T : {prototype:WritableStream; new<W=any>(sink?:NshStreamSink<W>,strategy?:NshStreamStrategy<W>):WritableStream<W>};
interface NshPipeOptions { preventClose?:boolean; preventAbort?:boolean; preventCancel?:boolean; signal?:AbortSignal }
interface TransformStreamDefaultController<O = any> {
  readonly desiredSize:number|null;
  enqueue(chunk?:O):void;
  error(reason?:unknown):void;
  terminate():void;
}
interface NshTransformer<I,O> {
  start?(controller:TransformStreamDefaultController<O>):void|Promise<void>;
  transform?(chunk:I, controller:TransformStreamDefaultController<O>):void|Promise<void>;
  flush?(controller:TransformStreamDefaultController<O>):void|Promise<void>;
  cancel?(reason:any):void|Promise<void>;
}
interface TransformStream<I = any, O = any> {
  readonly readable:ReadableStream<O>;
  readonly writable:WritableStream<I>;
}
interface TextEncoderStream {
  readonly encoding:string;
  readonly readable:ReadableStream<Uint8Array<ArrayBuffer>>;
  readonly writable:WritableStream<string>;
}
interface TextDecoderStream {
  readonly encoding:string;
  readonly fatal:boolean;
  readonly ignoreBOM:boolean;
  readonly readable:ReadableStream<string>;
  readonly writable:WritableStream<ArrayBuffer|ArrayBufferView<ArrayBuffer>>;
}
declare var TransformStream: typeof globalThis extends {onmessage:any; TransformStream:infer T} ? T : {prototype:TransformStream; new<I=any,O=any>(transformer?:NshTransformer<I,O>,writableStrategy?:NshStreamStrategy<I>,readableStrategy?:NshStreamStrategy<O>):TransformStream<I,O>};
declare var TransformStreamDefaultController: typeof globalThis extends {onmessage:any; TransformStreamDefaultController:infer T} ? T : {prototype:TransformStreamDefaultController; new(token:never):TransformStreamDefaultController};
declare var TextEncoderStream: typeof globalThis extends {onmessage:any; TextEncoderStream:infer T} ? T : {prototype:TextEncoderStream; new():TextEncoderStream};
declare var TextDecoderStream: typeof globalThis extends {onmessage:any; TextDecoderStream:infer T} ? T : {prototype:TextDecoderStream; new(label?:string,options?:{fatal?:boolean;ignoreBOM?:boolean}):TextDecoderStream};
interface EventInit { bubbles?: boolean; cancelable?: boolean; composed?: boolean }
interface NshEventPhases {
  readonly NONE: 0;
  readonly CAPTURING_PHASE: 1;
  readonly AT_TARGET: 2;
  readonly BUBBLING_PHASE: 3;
}
interface Event extends NshEventPhases {
  readonly type: string;
  readonly target: EventTarget | null;
  readonly currentTarget: EventTarget | null;
  readonly srcElement: EventTarget | null;
  readonly eventPhase: number;
  readonly timeStamp: number;
  readonly bubbles: boolean;
  readonly cancelable: boolean;
  readonly composed: boolean;
  readonly defaultPrevented: boolean;
  readonly isTrusted: boolean;
  cancelBubble: boolean;
  returnValue: boolean;
  preventDefault(): void;
  stopPropagation(): void;
  stopImmediatePropagation(): void;
  composedPath(): EventTarget[];
  initEvent(type: string, bubbles?: boolean, cancelable?: boolean): void;
}
declare var Event: typeof globalThis extends {onmessage: any; Event: infer T} ? T : NshEventPhases & {
  prototype: Event;
  new(type: string, init?: EventInit): Event;
};
interface CustomEvent<T = any> extends Event { readonly detail: T }
declare var CustomEvent: typeof globalThis extends {onmessage: any; CustomEvent: infer T} ? T : {
  prototype: CustomEvent;
  new<T>(type: string, init?: EventInit & {detail?: T}): CustomEvent<T>;
};
interface EventListenerOptions { capture?: boolean }
interface AddEventListenerOptions extends EventListenerOptions { once?: boolean; passive?: boolean; signal?: AbortSignal }
type NshEventListener = ((event: Event) => void) | {handleEvent(event: Event): void} | null;
interface EventTarget {
  addEventListener(type: string, fn: NshEventListener, options?: AddEventListenerOptions | boolean): void;
  removeEventListener(type: string, fn: NshEventListener, options?: EventListenerOptions | boolean): void;
  dispatchEvent(event: Event): boolean;
}
declare var EventTarget: typeof globalThis extends {onmessage: any; EventTarget: infer T} ? T : {
  prototype: EventTarget;
  new(): EventTarget;
};
interface NshSocketEvent extends Event { readonly target: WebSocket }
interface WebSocketMessageEvent extends NshSocketEvent { readonly data: string | Blob | ArrayBuffer }
interface WebSocketCloseEvent extends NshSocketEvent { readonly code: number; readonly reason: string; readonly wasClean: boolean }
interface WebSocketErrorEvent extends NshSocketEvent { readonly message: string }
interface NshSocketEvents {
  open: NshSocketEvent;
  message: WebSocketMessageEvent;
  close: WebSocketCloseEvent;
  error: WebSocketErrorEvent;
}
type NshSocketHandlers = typeof globalThis extends {onmessage: any} ? {} : {
  [K in keyof NshSocketEvents as `on${K}`]: ((this: WebSocket, event: NshSocketEvents[K]) => void) | null;
};
interface NshSocketStates {
  readonly CONNECTING: 0;
  readonly OPEN: 1;
  readonly CLOSING: 2;
  readonly CLOSED: 3;
}
interface SymbolConstructor { readonly dispose: unique symbol }
type NshSocketStatus = typeof globalThis extends {onmessage: any} ? {} : {readonly readyState: number};
interface WebSocket extends EventTarget, NshSocketStates, NshSocketHandlers, NshSocketStatus {
  readonly url: string;
  readonly protocol: string;
  readonly extensions: string;
  readonly bufferedAmount: number;
  binaryType: "blob" | "arraybuffer";
  send(data: string | Blob | ArrayBuffer | ArrayBufferView): void;
  close(code?: number, reason?: string): void;
  addEventListener<K extends keyof NshSocketEvents>(type: K, fn: (event: NshSocketEvents[K]) => void, options?: AddEventListenerOptions | boolean): void;
  addEventListener(type: string, fn: NshEventListener, options?: AddEventListenerOptions | boolean): void;
  removeEventListener<K extends keyof NshSocketEvents>(type: K, fn: (event: NshSocketEvents[K]) => void, options?: EventListenerOptions | boolean): void;
  removeEventListener(type: string, fn: NshEventListener, options?: EventListenerOptions | boolean): void;
}
declare var WebSocket: typeof globalThis extends {onmessage: any; WebSocket: infer T} ? T : NshSocketStates & {
  prototype: WebSocket;
  new(url: string | URL, protocols?: string | string[]): WebSocket;
};
declare module "net" {
  export interface ConnectOptions { host: string; port: number }
  export class Socket {
    dispose(): void;
    [Symbol.dispose](): void;
    private constructor();
    read(size?: number): Promise<Uint8Array | null>;
    write(data: string): Promise<void>;
    close(): void;
  }
  export function connect(options: ConnectOptions): Promise<Socket>;
  const net: { connect: typeof connect };
  export default net;
}
declare module "websocket" {
  export interface WebSocketConnectOptions { headers?: Record<string,string> }
  export function connect(url: string, options?: WebSocketConnectOptions | null): Promise<WebSocketConnection>;
  export class WebSocketConnection {
    private constructor();
    write(data: string | Uint8Array): Promise<void>;
    read(): Promise<string | Uint8Array | null>;
    close(code?: number | null, reason?: string | null): Promise<void>;
    readonly closeCode: number | null;
    readonly closeReason: string | null;
    dispose(): void;
    [Symbol.dispose](): void;
  }
  const api: {connect: typeof connect};
  export default api;
}

interface AbortSignal extends EventTarget {
  readonly aborted: boolean;
  readonly reason: any;
  onabort: typeof globalThis extends {onmessage: any}
    ? ((this: AbortSignal, event: Event) => any) | null
    : ((event: Event) => void) | null;
  throwIfAborted(): void;
}
declare var AbortSignal: typeof globalThis extends {onmessage: any; AbortSignal: infer T} ? T : {
  prototype: AbortSignal;
  abort(reason?: any): AbortSignal;
  timeout(ms: number): AbortSignal;
  any(signals: Iterable<AbortSignal>): AbortSignal;
};
interface AbortController { readonly signal: AbortSignal; abort(reason?: any): void }
declare var AbortController: typeof globalThis extends {onmessage: any; AbortController: infer T} ? T : {prototype: AbortController; new(): AbortController};
interface DOMException extends Error { readonly code: number }
declare var DOMException: typeof globalThis extends {onmessage: any; DOMException: infer T} ? T : {prototype: DOMException; new(message?: string, name?: string): DOMException};
type NshHeadersInit = Headers | Record<string, string> | [string, string][];
interface Headers {
  getSetCookie(): string[];
  get(key: string): string | null;
  has(key: string): boolean;
  set(key: string, value: string): void;
  append(key: string, value: string): void;
  delete(key: string): void;
  forEach(fn: (value: string, name: string, headers: Headers) => void, receiver?: any): void;
  entries(): IterableIterator<[string, string]>;
  keys(): IterableIterator<string>;
  values(): IterableIterator<string>;
  [Symbol.iterator](): IterableIterator<[string, string]>;
}
declare var Headers: typeof globalThis extends {onmessage: any; Headers: infer T} ? T : {prototype: Headers; new(init?: NshHeadersInit): Headers};
interface ReadableStreamDefaultReader<R = any> {
  readonly closed: Promise<void>;
  read(): Promise<{done: false; value: R} | {done: true; value?: undefined}>;
  cancel(reason?: any): Promise<void>;
  releaseLock(): void;
}
interface ReadableStream<R = any> {
  readonly locked: boolean;
  getReader(): ReadableStreamDefaultReader<R>;
  getReader(options:{mode:"byob"}): ReadableStreamBYOBReader;
  tee(): [ReadableStream<R>, ReadableStream<R>];
  pipeThrough<T>(pair:{readable:ReadableStream<T>;writable:WritableStream<R>},options?:NshPipeOptions): ReadableStream<T>;
  pipeTo(destination:WritableStream<R>,options?:NshPipeOptions):Promise<void>;
  values(options?:{preventCancel?:boolean}): AsyncIterableIterator<R>;
  cancel(reason?: any): Promise<void>;
  [Symbol.asyncIterator](): AsyncIterableIterator<R>;
}
interface Body {
  readonly bodyUsed: boolean;
  readonly body: ReadableStream<Uint8Array<ArrayBuffer>> | null;
  arrayBuffer(): Promise<ArrayBuffer>;
  bytes(): Promise<Uint8Array<ArrayBuffer>>;
  text(): Promise<string>;
  json(): Promise<any>;
  blob(): Promise<Blob>;
  formData(): Promise<FormData>;
}
type NshBodyInit = string | ArrayBuffer | ArrayBufferView | Blob | FormData | URLSearchParams | ReadableStream<Uint8Array>;
// Augment the DOM constructor as well as the standalone NSH signature.
interface RequestInit { duplex?: "half" }
interface NshRequestInit {
  duplex?: RequestInit["duplex"];
  method?: string;
  body?: NshBodyInit | null;
  headers?: NshHeadersInit;
  redirect?: "manual" | "follow" | "error";
  signal?: AbortSignal | null;
}
interface Request extends Body {
  readonly duplex: "half";
  readonly method: string;
  readonly url: string;
  readonly signal: AbortSignal;
  readonly headers: Headers;
  readonly redirect: "manual" | "follow" | "error";
  clone(): Request;
}
declare var Request: typeof globalThis extends {onmessage: any; Request: infer T} ? T : {
  prototype: Request;
  new(input: string | Request | URL, init?: NshRequestInit): Request;
};
interface NshResponseInit { status?: number; statusText?: string; headers?: NshHeadersInit }
interface Response extends Body {
  readonly type: "basic" | "cors" | "default" | "error" | "opaque" | "opaqueredirect";
  readonly url: string;
  readonly status: number;
  readonly statusText: string;
  readonly ok: boolean;
  readonly redirected: boolean;
  readonly headers: Headers;
  clone(): Response;
}
declare var Response: typeof globalThis extends {onmessage: any; Response: infer T} ? T : {
  prototype: Response;
  new(body?: NshBodyInit | null, init?: NshResponseInit): Response;
  json(value: any, init?: NshResponseInit): Response;
  error(): Response;
  redirect(url: URL | string, status?: number): Response;
};
type NshAssetResponse = Response;
declare function fetch(input: string | Request | URL, init?: NshRequestInit): Promise<Response>;
interface Performance { now(): number; readonly timeOrigin: number }
declare var performance: Performance;

declare module "nsh" {
  export type EasingCurveName = "quad" | "cubic" | "poly" | "sin" | "circle" | "exp" | "elastic" | "back" | "bounce";
  export type StepPosition = "jump-start" | "jump-end" | "jump-none" | "jump-both" | "start" | "end";
  export interface EasingCurve { curve: EasingCurveName; param?: number; mode: "in" | "out" | "inOut" }
  export interface EasingSteps { steps: number; position?: StepPosition }
  export type Easing = "linear" | "ease" | "easeIn" | "easeOut" | "easeInOut" | [number, number, number, number] | EasingCurve | EasingSteps;
  export interface EasingModule {
    linear: Easing; ease: Easing;
    quad: EasingCurve; cubic: EasingCurve; sin: EasingCurve; circle: EasingCurve; exp: EasingCurve; bounce: EasingCurve;
    poly(n?: number): EasingCurve; elastic(bounciness?: number): EasingCurve; back(s?: number): EasingCurve;
    bezier(x1: number, y1: number, x2: number, y2: number): Easing;
    steps(count: number, position?: StepPosition): EasingSteps;
    in(e: Easing): Easing; out(e: Easing): Easing; inOut(e: Easing): Easing;
    sample(easing: Easing, count: number): number[];
  }
  export const Easing: EasingModule;
  export interface TimingConfig { duration?: number; delay?: number; easing?: Easing; frameRate?: number }
  export interface SpringConfig { toValue: number; stiffness?: number; damping?: number; mass?: number; velocity?: number; frameRate?: number }
  export interface DecayConfig { velocity?: number; deceleration?: number; clamp?: [number, number]; bounce?: number; frameRate?: number }
  export interface Keyframe { value: number | string; offset?: number; easing?: Easing }
  export type KeyframeValue = number | string | Keyframe;
  export type PlaybackDirection = "normal" | "reverse" | "alternate" | "alternate-reverse";
  export interface KeyframeTiming extends TimingConfig { iterations?: number | "infinite"; direction?: PlaybackDirection }
  export interface KeyframesConfig extends KeyframeTiming { keyframes: KeyframeValue[] }
  export type Extrapolation = "extend" | "clamp" | "identity";
  export interface CompositeAnimation {
    start(callback?: (result: { finished: boolean }) => void): Promise<{ finished: boolean }>;
    stop(): void;
    reset(): void;
  }
  export class AnimatedNode {
    constructor(inputs?: AnimatedNode[]);
    interpolate(config: {inputRange: number[]; outputRange: number[] | string[]; easing?: Easing;
      extrapolate?: Extrapolation; extrapolateLeft?: Extrapolation; extrapolateRight?: Extrapolation}): AnimatedNode;
    diffClamp(min: number | AnimatedNode, max: number | AnimatedNode, options?: {snap?: boolean}): AnimatedNode;
    add(n: AnimatedNode | number): AnimatedNode;
    sub(n: AnimatedNode | number): AnimatedNode;
    mul(n: AnimatedNode | number): AnimatedNode;
    div(n: AnimatedNode | number): AnimatedNode;
    mod(n: AnimatedNode | number): AnimatedNode;
  }
  export class AnimatedValue extends AnimatedNode {
    constructor(value: number);
    set(value: number): void;
    stop(): Promise<{value: number}>;
    getValue(): Promise<number>;
    setOffset(offset: number): void;
    flattenOffset(): void;
    extractOffset(): void;
    timing(to: number, config?: TimingConfig): Promise<{finished: boolean}>;
    spring(to: number, config?: Omit<SpringConfig, "toValue">): Promise<{finished: boolean}>;
    decay(config?: DecayConfig): Promise<{finished: boolean}>;
    keyframes(frames: KeyframeValue[], options?: KeyframeTiming): Promise<{finished: boolean}>;
  }
  export function createAnimatedValue(value?: number): AnimatedValue;
  export interface AnimatedModule {
    timing(v: AnimatedValue, config: TimingConfig & {toValue: number}): CompositeAnimation;
    spring(v: AnimatedValue, config: SpringConfig): CompositeAnimation;
    decay(v: AnimatedValue, config?: DecayConfig): CompositeAnimation;
    sequence(list: CompositeAnimation[]): CompositeAnimation;
    parallel(list: CompositeAnimation[], config?: {stopTogether?: boolean}): CompositeAnimation;
    stagger(ms: number, list: CompositeAnimation[], config?: {from?: "first" | "last" | "center" | number}): CompositeAnimation;
    delay(ms: number): CompositeAnimation;
    loop(animation: CompositeAnimation, config?: {iterations?: number; resetBeforeIteration?: boolean}): CompositeAnimation;
    keyframes(v: AnimatedValue, config: KeyframesConfig): CompositeAnimation;
    add(a: AnimatedNode, b: AnimatedNode | number): AnimatedNode;
    subtract(a: AnimatedNode, b: AnimatedNode | number): AnimatedNode;
    multiply(a: AnimatedNode, b: AnimatedNode | number): AnimatedNode;
    divide(a: AnimatedNode, b: AnimatedNode | number): AnimatedNode;
    modulo(a: AnimatedNode, b: AnimatedNode | number): AnimatedNode;
    diffClamp(a: AnimatedNode, min: number | AnimatedNode, max: number | AnimatedNode, options?: {snap?: boolean}): AnimatedNode;
    sampleSpring(config: SpringConfig & {from?: number}, fps?: number): number[];
    sampleDecay(config: DecayConfig & {from?: number}, fps?: number): number[];
  }
  export const Animated: AnimatedModule;
  export type MotionName = "fadeIn" | "fadeInUp" | "fadeInDown" | "fadeInLeft" | "fadeInRight" | "zoomIn" | "popIn" | "bounceIn" | "slideInUp" | "slideInDown" | "flipInX" | "flipInY" | "fadeOut" | "fadeOutUp" | "fadeOutDown" | "fadeOutLeft" | "fadeOutRight" | "zoomOut" | "popOut" | "slideOutDown" | "slideOutUp" | "shake" | "headShake" | "wiggle" | "swing" | "pulse" | "heartbeat" | "rubberBand" | "jello" | "tada" | "jump" | "flash" | "spin" | "float" | "breathe" | "sway" | "bob" | "glow";
  export type MotionChannel = "opacity" | "translateX" | "translateY" | "rotate" | "rotateX" | "rotateY" | "scale" | "scaleX" | "scaleY";
  export type MotionFrame = Partial<Record<MotionChannel, number | string>> & {offset?: number; easing?: Easing};
  export type MotionSpring = Pick<SpringConfig, "stiffness" | "damping" | "mass">;
  export interface MotionPlayOptions extends KeyframeTiming { spring?: MotionSpring; ignoreReduceMotion?: boolean }
  export interface MotionSpec extends MotionPlayOptions {
    keyframes: Partial<Record<MotionChannel, KeyframeValue[]>> | MotionFrame[];
  }
  export interface MotionPreset extends MotionSpec { kind: "enter" | "exit" | "attention" | "loop" }
  export interface MotionOptions extends MotionPlayOptions { initial?: Partial<Record<MotionChannel, number>>; enter?: MotionName | MotionSpec }
  export type MotionTransform = [{translateX: AnimatedValue}, {translateY: AnimatedValue}, {rotate: AnimatedValue},
    {rotateX: AnimatedValue}, {rotateY: AnimatedValue}, {scaleX: AnimatedNode}, {scaleY: AnimatedNode}];
  export interface Motion extends Readonly<Record<MotionChannel, AnimatedValue>> {
    readonly style: { opacity: AnimatedValue; transform: MotionTransform };
    readonly transform: MotionTransform;
    play(spec: MotionName | MotionSpec, options?: MotionPlayOptions): Promise<{finished:boolean}>;
    animation(spec: MotionName | MotionSpec, options?: MotionPlayOptions): CompositeAnimation;
    stop(): void;
    reset(): void;
  }
  export function createMotion(options?: MotionOptions): Motion;
  export const motions: Record<MotionName, MotionPreset>;
  export type LayoutAnimationType = "easeInEaseOut" | "easeIn" | "easeOut" | "linear" | "keyboard" | "spring" | "bezier";
  export type LayoutAnimationProperty = "opacity" | "scaleXY" | "scale";
  export type LayoutAnimationTypes = { readonly [T in LayoutAnimationType]: T };
  export type LayoutAnimationProperties = { readonly [P in "opacity" | "scaleXY"]: P };
  export interface LayoutAnimationAnimation extends MotionSpring {
    type?: LayoutAnimationType; property?: LayoutAnimationProperty; duration?: number; delay?: number;
    springDamping?: number; bezier?: [number,number,number,number];
  }
  export interface LayoutAnimationConfig {
    duration: number; create?: LayoutAnimationAnimation; update?: LayoutAnimationAnimation; delete?: LayoutAnimationAnimation;
  }
  export interface LayoutAnimationPresets { linear: LayoutAnimationConfig; easeInEaseOut: LayoutAnimationConfig; spring: LayoutAnimationConfig }
  export interface LayoutAnimationModule {
    Types: LayoutAnimationTypes; Properties: LayoutAnimationProperties; Presets: LayoutAnimationPresets;
    configureNext(config: LayoutAnimationConfig, onEnd?: () => void): void;
    create(duration: number, type?: LayoutAnimationType, property?: LayoutAnimationProperty): LayoutAnimationConfig;
    linear(onEnd?: () => void): void;
    easeInEaseOut(onEnd?: () => void): void;
    spring(onEnd?: () => void): void;
  }
  export const LayoutAnimation: LayoutAnimationModule;

  export type ColorScheme = "light" | "dark";
  export interface Theme {
    cssVars: { theme?: Record<string, string>; light?: Record<string, string>; dark?: Record<string, string> };
  }
  export interface Tokens {
    foreground: string;
    background: string;
    primary: string;
    radius: number;
  }
  export type EnvValue = `env(${string})` | `calc(${string})`;
  export type Dim = number | "auto" | `${number}%`;
  export type Color = string | number;

  export type StyleProp<T = Style> = T | false | null | undefined | readonly StyleProp<T>[];
  export interface RegisteredFont { family: string }
  export interface StateStyle {
    color?: Color;
    backgroundColor?: Color;
    borderColor?: Color;
    borderWidth?: number;
    outlineWidth?: number;
    outlineOffset?: number;
    outlineColor?: Color;
    outlineStyle?: "solid" | "dashed" | "dotted" | "none" | "hidden";
    borderRadius?: number;
    opacity?: number;
    transitionMs?: number;
  }

  export interface BoxShadowLayer {
    x: number;
    y: number;
    blur?: number;
    spread?: number;
    color?: Color;
    inset?: boolean;
  }
  export interface MacOsBackdrop {
    material?: "titlebar" | "selection" | "menu" | "popover" | "sidebar" | "headerView" | "sheet" |
      "windowBackground" | "hudWindow" | "fullScreenUI" | "toolTip" | "contentBackground" |
      "underWindowBackground" | "underPageBackground";
    blending?: "withinWindow" | "behindWindow";
    state?: "active" | "inactive" | "followsWindowActiveState";
  }
  export interface Style {
    fill?: "none" | "currentColor" | Color;
    stroke?: "none" | "currentColor" | Color;
    strokeDasharray?: number | string;
    strokeWidth?: number | string;
    accentColor?: Style["color"];
    verticalAlign?: "baseline" | "text-top" | "text-bottom" | "middle" | "sub" | "super" | number | `${number}px` | `${number}rem` | `${number}%`;
    mixBlendMode?: "normal" | "multiply" | "screen" | "overlay" | "darken" | "lighten" | "color-dodge" |
      "color-burn" | "hard-light" | "soft-light" | "difference" | "exclusion" | "hue" | "saturation" |
      "color" | "luminosity" | "plus-darker" | "plus-lighter";
    clipPath?: string;
    backgroundImage?: string;
    maskImage?: string;
    filter?: string;
    backdropFilter?: string;
    glassEffect?: "none" | "regular" | "clear" | "regular interactive" | "clear interactive";
    glassTintColor?: Color | null;
    boxShadow?: string | BoxShadowLayer[];
    textShadow?: string | ReadonlyArray<Omit<BoxShadowLayer, "spread" | "inset">>;
    borderStyle?: "solid" | "dashed" | "dotted" | "none" | "hidden";
    borderCurve?: "circular" | "continuous";
    borderStartWidth?: number;
    borderEndWidth?: number;
    borderStartColor?: Color;
    borderEndColor?: Color;
    borderTopLeftRadius?: number;
    borderTopRightRadius?: number;
    borderBottomLeftRadius?: number;
    borderBottomRightRadius?: number;
    borderTopStartRadius?: number;
    borderTopEndRadius?: number;
    borderBottomStartRadius?: number;
    borderBottomEndRadius?: number;
    borderTopWidth?: number;
    borderTopColor?: Color;
    borderRightWidth?: number;
    borderRightColor?: Color;
    borderBottomWidth?: number;
    borderBottomColor?: Color;
    borderLeftWidth?: number;
    borderLeftColor?: Color;
    display?: "flex" | "block" | "grid" | "none";
    gridTemplateColumns?: string;
    gridTemplateRows?: string;
    gridAutoColumns?: string;
    gridAutoRows?: string;
    gridAutoFlow?: "row" | "column" | "dense" | "row dense" | "column dense";
    gridColumn?: number | string;
    gridColumnStart?: number | string;
    gridColumnEnd?: number | string;
    gridRow?: number | string;
    gridRowStart?: number | string;
    gridRowEnd?: number | string;
    justifyItems?: ViewStyle["alignItems"];
    justifySelf?: ViewStyle["alignSelf"];
    flexDirection?: "row" | "column" | "row-reverse" | "column-reverse";
    overflow?: "visible" | "hidden";
    zIndex?: number;
    userSelect?: "auto" | "none" | "text";
    flexWrap?: "nowrap" | "wrap" | "wrap-reverse";
    justifyContent?: ViewStyle["alignContent"];
    alignSelf?: "auto" | "flex-start" | "flex-end" | "center" | "stretch" | "baseline" | "start" | "end" | "self-start" | "self-end" | "normal";
    alignItems?: "auto" | "flex-start" | "flex-end" | "center" | "stretch" | "baseline" | "start" | "end" | "self-start" | "self-end" | "normal";
    visibility?: "visible" | "hidden" | "collapse";
    cursor?: "auto" | "default" | "pointer" | "text" | "wait" | "progress" |
      "help" | "crosshair" | "move" | "grab" | "grabbing" | "not-allowed" |
      "zoom-in" | "zoom-out" | "col-resize" | "row-resize" | "nwse-resize" | "nesw-resize" |
      "nw-resize" | "se-resize" | "ne-resize" | "sw-resize" | "ew-resize" | "ns-resize" |
      "n-resize" | "e-resize" | "s-resize" | "w-resize" | "none";
    pointerEvents?: "auto" | "none" | "box-only" | "box-none";
    position?: "absolute" | "relative" | "sticky" | "static" | "fixed";
    direction?: "ltr" | "rtl" | "inherit";
    start?: Dim;
    end?: Dim;
    inset?: Dim;
    top?: Dim | AnimatedNode;
    right?: Dim;
    bottom?: Dim;
    left?: Dim | AnimatedNode;
    flexBasis?: Dim;
    boxSizing?: "border-box" | "content-box";
    aspectRatio?: number | string;
    flex?: number | string;
    alignContent?: "normal" | "flex-start" | "flex-end" | "start" | "end" | "center" | "space-between" | "space-around" | "space-evenly" | "stretch";
    flexGrow?: number;
    flexShrink?: number;
    width?: Dim;
    height?: Dim;
    minWidth?: Dim;
    minHeight?: Dim;
    maxWidth?: Dim;
    maxHeight?: Dim;
    padding?: number | EnvValue | `${number}%`;
    paddingHorizontal?: number | EnvValue | `${number}%`;
    paddingVertical?: number | EnvValue | `${number}%`;
    paddingTop?: number | EnvValue | `${number}%`;
    paddingRight?: number | EnvValue | `${number}%`;
    paddingBottom?: number | EnvValue | `${number}%`;
    paddingStart?: number | EnvValue | `${number}%`;
    paddingEnd?: number | EnvValue | `${number}%`;
    paddingLeft?: number | EnvValue | `${number}%`;
    margin?: Dim | EnvValue;
    marginHorizontal?: Dim | EnvValue;
    marginVertical?: Dim | EnvValue;
    marginTop?: Dim | EnvValue;
    marginRight?: Dim | EnvValue;
    marginBottom?: Dim | EnvValue;
    marginStart?: Dim | EnvValue;
    marginEnd?: Dim | EnvValue;
    marginLeft?: Dim | EnvValue;
    gap?: number;
    rowGap?: number;
    columnGap?: number;
    backgroundColor?: Color;
    borderColor?: Color;
    borderWidth?: number;
    outlineWidth?: number;
    outlineOffset?: number;
    outlineColor?: Color;
    outlineStyle?: "solid" | "dashed" | "dotted" | "none" | "hidden";
    borderRadius?: number;
    opacity?: number | AnimatedNode;
    translate?: number | string | AnimatedNode | readonly [number | string | AnimatedNode, number | string | AnimatedNode];
    rotate?: number | string | AnimatedNode;
    scale?: number | string | AnimatedNode | readonly [number | AnimatedNode, number | AnimatedNode];
    transform?: string | readonly Partial<Record<"translateX" | "translateY" | "scale" | "scaleX" | "scaleY" | "perspective" | "rotate" | "rotateZ" | "rotateX" | "rotateY" | "skewX" | "skewY", number | string | AnimatedNode>>[];
    transformOrigin?: string | readonly [number | string, number | string, (number | string)?];
    backfaceVisibility?: "visible" | "hidden";
    transitionMs?: number;
    animationName?: "none" | "spin" | "ping" | "pulse" | "bounce";
    animationDuration?:number | string;
    animationDelay?:number | string;
    animationTimingFunction?:string;
    animationIterationCount?:number | "infinite";
    animationFrameRate?:number;
    transitionProperty?: string;
    transitionDuration?: number | `${number}ms` | `${number}s`;
    transitionDelay?: number | `${number}ms` | `${number}s`;
    transitionTimingFunction?: "linear" | "ease" | "ease-in" | "ease-out" | "ease-in-out" | `cubic-bezier(${string})` | `spring(${string})`;
    tintColor?: Color;
    selectionColor?: Color;
    caretColor?: Color;
    placeholderColor?: Color;
    imageRendering?: "auto" | "pixelated";
    objectPosition?: string;
    objectFit?: "contain" | "cover" | "fill" | "none" | "scale-down";
    color?: Color;
    textIndent?: number | `${number}em`;
    fontSize?: number;
    fontWeight?: "normal" | "bold" | `${number}` | number;
    hoverBg?: Color;
    activeBg?: Color;
    hoverStyle?: StyleProp<StateStyle>;
    activeStyle?: StyleProp<StateStyle>;
    focusStyle?: StyleProp<StateStyle>;
    disabledStyle?: StyleProp<StateStyle>;
  }

  export interface Signal<T> {
    (): T;
    get(): T;
    peek(): T;
    set: (next: T) => void;
    update(fn: (prev: T) => T): void;
  }

  export type Accessor<T> = () => T;
  export type ResourceState = "unresolved" | "pending" | "ready" | "refreshing" | "errored";
  export type ResourceSource<S> = S | false | null | undefined | (() => S | false | null | undefined);
  export interface ResourceInfo {
    signal: AbortSignal;
    refetching: boolean;
  }
  export interface ResourceOptions<T> { initialValue?: T }
  export interface ResourceControls<T> {
    loading(): boolean;
    error(): unknown;
    state(): ResourceState;
    refetch(): void;
    mutate(value: T): T;
  }
  export interface Resource<T> extends Accessor<T | undefined>, ResourceControls<T> {}
  export interface InitializedResource<T> extends Accessor<T>, ResourceControls<T> {}
  export function resource<T>(fetcher: (info: ResourceInfo) => T | Promise<T>, options: ResourceOptions<T> & {initialValue: T}): InitializedResource<T>;
  export function resource<T>(fetcher: (info: ResourceInfo) => T | Promise<T>, options?: ResourceOptions<T>): Resource<T>;
  export function resource<S, T>(source: ResourceSource<S>, fetcher: (source: S, info: ResourceInfo) => T | Promise<T>, options: ResourceOptions<T> & {initialValue: T}): InitializedResource<T>;
  export interface Context<T> extends Accessor<T> {
    Provider(props: { value: T; children?: JSX.Element }): JSX.Element;
  }

  export type NodeId = number;
  export interface AppInfo {
    readonly id: string | null;
    readonly name: string | null;
    readonly version: string | null;
    readonly build: number | null;
    readonly development: boolean;
  }
  export type InputModality = "keyboard" | "pointer";
  export type FpsMode = "expanded" | "collapsed" | "hidden";
  export interface PerfStats {
    readonly fps: number;
    readonly refreshRate: number | null;
    readonly dropped: number;
    readonly memory: number | null;
  }
  export type NetworkKind = "unknown" | "none" | "wifi" | "cellular" | "wired" | "other";
  export type CellularDataState = "unknown" | "restricted" | "notRestricted";
  export interface NetworkState {
    readonly online: boolean;
    readonly kind: NetworkKind;
    readonly expensive: boolean;
    readonly constrained: boolean;
    readonly cellularData: CellularDataState;
  }
  export interface LocaleSettings {
    readonly languages: readonly string[];
    readonly timeZone: string;
    readonly firstDayOfWeek: 1 | 2 | 3 | 4 | 5 | 6 | 7;
    readonly hourCycle: "h11" | "h12" | "h23" | "h24";
    readonly measurementSystem: "metric" | "us" | "uk";
    readonly temperatureUnit: "celsius" | "fahrenheit";
  }
  export type SizeClass = "compact" | "regular";
  export interface Bounds extends Point, Size {}
  export interface Edges { top:number; right:number; bottom:number; left:number }
  export interface ReservedRegion {
    readonly kind: "occlusion" | "division";
    readonly bounds: Bounds;
  }
  export interface Size { width: number; height: number }
  export type PointerType = "mouse" | "touch" | "pen";
  export interface PanActivation {
    activeOffsetX?: number; activeOffsetY?: number; failOffsetX?: number; failOffsetY?: number;
    direction?: "left" | "right" | "up" | "down"; edge?: "left" | "right" | "top" | "bottom";
  }
  export interface PanEvent {
    origin: Point; translation: Point; velocity: Point; cancelled:boolean; value?: Partial<Point>;
  }
  export interface PinchEvent {
    position:Point; pagePosition:Point; delta:number; phase:"start"|"move"|"end"; modifiers:Modifiers;
  }
  export interface KeyEvent {
    key: string; code: string; modifiers: Modifiers; timestamp: number;
    repeat: boolean; defaultPrevented: boolean; cancelled: boolean; isComposing: boolean;
  }
  export interface Modifiers {
    control: boolean; alt: boolean; shift: boolean; platform: boolean; altGraph: boolean;
  }
  export interface CoalescedSample {
    pageX: number; pageY: number; locationX: number; locationY: number;
    pressure: number; tiltX: number; tiltY: number; timestamp: number;
  }
  export interface TouchPoint extends CoalescedSample {
    target: NodeId; identifier: number; pointerType: PointerType;
    eraser: boolean; barrel: boolean; coalesced: CoalescedSample[];
  }
  export interface GestureResponderEvent extends TouchPoint {
    touches: TouchPoint[]; changedTouches: TouchPoint[];
    nativeEvent: GestureResponderEvent; modifiers: Modifiers;
    stopPropagation(): void;
  }
  export interface ContextMenuEvent {
    position: {x:number; y:number};
    pagePosition: {x:number; y:number};
    pointerType: PointerType | null;
    modifiers: Modifiers;
  }
  export type MouseButton = "left" | "right" | "middle" | "back" | "forward";
  export interface WheelEvent {
    position: Point;
    pagePosition: Point;
    delta: Point;
    deltaMode: "points" | "lines";
    modifiers: Modifiers;
  }
  export interface MouseEvent extends ContextMenuEvent {
    pointerType: PointerType;
    pressedButton: MouseButton | null;
    button: MouseButton | null;
    pressure: number;
    tiltX: number;
    tiltY: number;
  }
  export interface ResponderGestureState {
    moveX:number; moveY:number; x0:number; y0:number;
    dx:number; dy:number; vx:number; vy:number; numberActiveTouches:number;
  }
  export interface PanResponderGestureState extends ResponderGestureState { stateID:number; }
  export type PanHandler<R = void> = (event:GestureResponderEvent, state:PanResponderGestureState) => R;
  export interface PanResponderCallbacks {
    onStartShouldSetPanResponder?:PanHandler<boolean>;
    onStartShouldSetPanResponderCapture?:PanHandler<boolean>;
    onMoveShouldSetPanResponder?:PanHandler<boolean>;
    onMoveShouldSetPanResponderCapture?:PanHandler<boolean>;
    onPanResponderGrant?:PanHandler;
    onPanResponderReject?:PanHandler;
    onPanResponderStart?:PanHandler;
    onPanResponderMove?:PanHandler;
    onPanResponderEnd?:PanHandler;
    onPanResponderRelease?:PanHandler;
    onPanResponderTerminate?:PanHandler;
    onPanResponderTerminationRequest?:PanHandler<boolean>;
    onShouldBlockNativeResponder?:PanHandler<boolean>;
  }
  export interface PanResponderInstance { panHandlers:TouchProps; }
  export const PanResponder: {create(config:PanResponderCallbacks):PanResponderInstance};
  export interface TouchProps {
    onStartShouldSetResponder?: (event:GestureResponderEvent, gestureState:ResponderGestureState) => boolean;
    onMoveShouldSetResponder?: (event:GestureResponderEvent, gestureState:ResponderGestureState) => boolean;
    onStartShouldSetResponderCapture?: (event:GestureResponderEvent, gestureState:ResponderGestureState) => boolean;
    onMoveShouldSetResponderCapture?: (event:GestureResponderEvent, gestureState:ResponderGestureState) => boolean;
    onResponderGrant?: (event:GestureResponderEvent) => void | boolean;
    onResponderReject?: (event:GestureResponderEvent) => void;
    onResponderStart?: (event:GestureResponderEvent) => void;
    onResponderMove?: (event:GestureResponderEvent) => void;
    onResponderEnd?: (event:GestureResponderEvent) => void;
    onResponderRelease?: (event:GestureResponderEvent) => void;
    onResponderTerminate?: (event:GestureResponderEvent) => void;
    onResponderTerminationRequest?: (event:GestureResponderEvent) => boolean;
    onMouseEnter?: (event: MouseEvent) => void;
    onMouseMove?: (event: MouseEvent) => void;
    onWheel?: (event: WheelEvent) => void;
    onMouseLeave?: (event: MouseEvent) => void;
    onMouseUp?: (event: MouseEvent) => void;
    onContextMenu?: (event: ContextMenuEvent) => void;
    onTouchStart?: (event: GestureResponderEvent) => void;
    onTouchMove?: (event: GestureResponderEvent) => void;
    onTouchEnd?: (event: GestureResponderEvent) => void;
    onTouchCancel?: (event: GestureResponderEvent) => void;
    onTouchStartCapture?: (event: GestureResponderEvent) => void;
    onTouchMoveCapture?: (event: GestureResponderEvent) => void;
    onTouchEndCapture?: (event: GestureResponderEvent) => void;
    onTouchCancelCapture?: (event: GestureResponderEvent) => void;
  }
  export interface LayoutEvent { bounds: Measurement["bounds"] }
  export interface Measurement {
    bounds: { origin: { x: number; y: number }; size: { width: number; height: number } };
    pagePosition: { x: number; y: number };
  }
  export type ScrollAlignment = "start" | "center" | "end" | "nearest";
  export interface RevealOptions {
    vertical?: ScrollAlignment;
    horizontal?: ScrollAlignment;
    animated?: boolean;
  }
  export interface NodeRef {
    readonly id: NodeId;
    focus(): void;
    blur(): void;
    selectAll(): void;
    clearSelection(): void;
    reveal(options?: RevealOptions): void;
    measure(): Promise<Measurement | null>;
    animateLayout(config?: LayoutAnimationAnimation): void;
  }
  // Platform pointers stay outside the VM.
  export interface ViewRef extends NodeRef {}
  export interface TextRef extends ViewRef {}
  export interface InputRef extends ViewRef {
    setSelection(start:number,end?:number): void;
    commitComposition(): void;
    insertText(text: string): void;
  }
  export interface ScrollEvent {
    zoomScale: number;
    offset: {x:number;y:number};
    size: {width:number;height:number};
    contentSize: {width:number;height:number};
  }
  export interface ScrollRef extends ViewRef {
    scrollToEnd(options?: { animated?: boolean }): void;
    zoomTo(options: { scale: number; x?: number; y?: number; animated?: boolean }): void;
    scrollTo(options: { x?: number; y?: number; animated?: boolean }): void;
  }
  export interface ImageRef extends ViewRef {}
  export interface OverlayRef extends ViewRef {}
  export interface ListRef extends Omit<ScrollRef,"zoomTo"> {
    scrollToIndex(options: { index: number; viewPosition?: number; viewOffset?: number; animated?: boolean }): void;
    scrollToOffset(options: { offset: number; animated?: boolean }): void;
    measureScrollPosition(): Promise<{ index: number; offset: number } | null>;
  }

  /** Called untracked on mount. Signals and assignments are cleared separately. */
  export type RefCallback<R extends NodeRef = NodeRef> =
    ((node: R) => void) & { readonly set?: never };
  export type Ref<R extends NodeRef = NodeRef> = R | Signal<R | null> | Signal<R | undefined> | RefCallback<R>;
  export type Component<P = {}> = (props: P) => JSX.Element;
  export type ComponentProps<C> = C extends Component<infer P> ? P : never;
  export type ViewStyle = Style;
  export type FontVariantName = "small-caps" | "oldstyle-nums" | "lining-nums" | "tabular-nums" | "proportional-nums";
  export type TextStyle = Style & {
    fontVariant?: FontVariantName[] | (string & {}); fontFeatureSettings?: string;
    fontStyle?: "normal" | "italic"; fontFamily?: string; lineHeight?: number;
    letterSpacing?: number | `${number}em`; numberOfLines?: number;
    textAlign?: "auto" | "left" | "right" | "center" | "justify" | "start" | "end";
    writingDirection?: "auto" | "ltr" | "rtl";
    fontSmoothing?: "auto" | "antialiased";
    textAlignVertical?: "auto" | "top" | "center" | "bottom";
    textOverflow?: "ellipsis" | "clip" | "ellipsis-start" | "ellipsis-middle";
    textDecorationLine?: "none" | "underline" | "line-through" | "underline line-through";
    textDecorationColor?: Style["color"];
    textTransform?: "none" | "uppercase" | "lowercase" | "capitalize";
    textDecorationStyle?: "solid" | "double" | "dotted" | "dashed" | "wavy";
    textDecorationThickness?: number | "auto" | "from-font";
    textUnderlineOffset?: number | "auto";
  };
  export interface ImageStyle extends ViewStyle {}
  export interface InputStyle extends TextStyle {}
  export interface Point { x: number; y: number }
  export interface PressEvent {
    position: Point;
    pagePosition: Point;
    modifiers: Modifiers;
    /** Consecutive pointer clicks, or zero for keyboard and accessibility activation. */
    clickCount: number;
  }
  export type PressHandler = (event: PressEvent) => void;
  export type InputChangeHandler = (value: string) => void;
  export type ScrollHandler = (offsetY: number, viewportHeight: number) => void;

  export type AccessibilityRole = "button" | "header" | "tab" | "image" | "text" | "link" | "checkbox" | "radio" | "group" | "switch" |
    "listbox" | "option" | "region" | "navigation" | "tree" | "treeitem" | "menuitemcheckbox" | "menuitemradio" | "dialog" | "alertdialog" | "textbox" | "tabpanel" | "status" | "toolbar" | "radiogroup" | "tablist" | "slider" | "menu" | "menuitem" | "combobox" | "spinbutton" | "alert" | "progressbar" | "grid" | "row" | "cell" | "table" | "rowgroup" | "columnheader" | "adjustable";
  export interface AccessibilityState {
    current?: "page" | boolean;
    selected?: boolean;
    expanded?: boolean;
    disabled?: boolean;
    invalid?: boolean;
    checked?: boolean | "mixed";
    busy?: boolean; hasPopup?: boolean; pressed?: boolean | "mixed";
  }
  export interface FileDragEvent {
    uris: string[];
    mimeTypes: string[];
    links: string[];
  }
  export interface FileDropEvent extends FileDragEvent {
    pagePosition?: { x: number; y: number };
    files: PickedFile[];
  }
  export interface CommonProps<S extends Style = ViewStyle, R extends NodeRef = ViewRef> extends TouchProps {
    /** Stable selector for headless UI tests. */
    testID?: string;
    tooltip?: JSX.Element | string;
    accessibilityLabel?: string;
    accessibilityHint?: string | null;
    accessibilityDescription?: string;
    accessibilityControls?: ViewRef | readonly ViewRef[] | null;
    accessibilityActiveDescendant?: ViewRef | null;
    accessibilityDescribedBy?: ViewRef | null;
    accessible?: boolean;
    focusable?: boolean;
    onFocusIn?: () => void;
    onFocusOut?: () => void;
    onFocus?: () => void;
    onBlur?: () => void;
    accessibilityElementsHidden?: boolean;
    accessibilityActions?: readonly { name: string; label?: string }[];
    onAccessibilityAction?: (event: { actionName: string }) => void;
    accessibilityValue?: { min?: number; max?: number; now?: number; text?: string };
    accessibilityLevel?: number;
    accessibilityLiveRegion?: "none" | "polite" | "assertive";
    importantForAccessibility?: "auto" | "yes" | "no" | "no-hide-descendants";
    accessibilityState?: AccessibilityState;
    role?: AccessibilityRole;
    hitSlop?: number | {top?:number;right?:number;bottom?:number;left?:number};
    ref?: Ref<R>;
    class?: string;
    className?: string;
    classList?: Record<string, boolean | null | undefined>;
    style?: StyleProp<S>;
    hoverStyle?: StyleProp<StateStyle>;
    activeStyle?: StyleProp<StateStyle>;
    focusStyle?: StyleProp<StateStyle>;
    disabledStyle?: StyleProp<StateStyle>;
    selectedStyle?: StyleProp<StateStyle>;
    checkedStyle?: StyleProp<StateStyle>;
    indeterminateStyle?: StyleProp<StateStyle>;
    expandedStyle?: StyleProp<StateStyle>;
    pressedStyle?: StyleProp<StateStyle>;
    focusWithinStyle?: StyleProp<StateStyle>;
    focusVisibleStyle?: StyleProp<StateStyle>;
    disabled?: boolean;
    onFileDragEnter?: (event: FileDragEvent) => void;
    onFileDragLeave?: () => void;
    onFileDrop?: (event: FileDropEvent) => void;
    onLayout?: (event: LayoutEvent) => void;
    onPress?: PressHandler;
    panActivation?: PanActivation;
    pan?: {x?:AnimatedValue; y?:AnimatedValue};
    pinch?: {scale?:AnimatedValue};
    rotation?: {angle?:AnimatedValue};
    onPanStart?: (event:PanEvent)=>void;
    onPanEnd?: (event:PanEvent)=>void;
    onPinchStart?: (event:{scale:number;velocity:number})=>void;
    onPinchEnd?: (event:{scale:number;velocity:number})=>void;
    onRotationStart?: (event:{rotation:number;velocity:number})=>void;
    onRotationEnd?: (event:{rotation:number;velocity:number})=>void;
    onPinch?: (event:PinchEvent)=>void;
    captureKeys?: "none" | "all" | "text" | readonly string[];
    onKeyDown?: (event: KeyEvent) => void;
    onKeyUp?: (event: KeyEvent) => void;
    onPressDown?: PressHandler;
    onPressUp?: PressHandler;
    onLongPress?: PressHandler;
    delayLongPress?: number;
  }

  export interface TextSelectionEndpoint { key: string; offset: number }
  export interface TextSelectionEvent {
    text: string;
    start?: number;
    bounds?: Measurement["bounds"];
    pageBounds?: Measurement["bounds"];
    anchor?: TextSelectionEndpoint;
    focus?: TextSelectionEndpoint;
    dragging: boolean;
  }
  export type BackdropMaterial = "ultraThin" | "thin" | "regular" | "thick" | "chrome";
  export interface IOSProps {
    backdropMaterial?: BackdropMaterial | null;
    scrollEdgeElement?: {scrollView: ViewRef; edge:"top"|"bottom"|"left"|"right"} | null;
  }
  export type HeaderSystemItem = "add" | "done" | "close" | "edit" | "compose" | "search" | "share" | "trash" | "save" | "cancel";
  export type HeaderItem = {
    key?: string; disabled?: boolean; sharesBackground?: boolean; badge?: string;
    onPress?: () => void; menu?: readonly import("nsh/desktop").MenuItem[];
  } & (
    {systemItem:HeaderSystemItem; label?:string; symbol?:never; title?:never} |
    {symbol:string; title?:string; label?:string; systemItem?:never} |
    {label:string; symbol?:never; title?:never; systemItem?:never}
  );
  export interface IOSNavPageHostProps extends IOSProps {
    headerRightSystemItem?: HeaderSystemItem; headerLeftSystemItem?: HeaderSystemItem;
    headerRightSymbol?: string; headerLeftSymbol?: string;
    headerRightItems?: readonly HeaderItem[]; headerLeftItems?: readonly HeaderItem[];
  }
  /** View attributes shared by component roots. A component can replace a
   * host field with its own, more specific prop or event. */
  export type ComponentHostProps = Pick<ViewProps,
    "class" | "className" | "classList" | "style" | "activeStyle" | "hoverStyle" | "focusStyle" |
    "focusWithinStyle" | "focusVisibleStyle" | "disabledStyle" | "testID" | "accessible" |
    "accessibilityLabel" | "accessibilityHint" | "accessibilityDescription" | "role" | "accessibilityState" |
    "accessibilityValue" | "accessibilityElementsHidden" | "importantForAccessibility" |
    "accessibilityLiveRegion" | "accessibilityActions" | "accessibilityLevel" | "accessibilityActiveDescendant" |
    "accessibilityControls" | "accessibilityDescribedBy" | "tooltip" | "focusable" | "onLayout" |
    "onFileDragEnter" | "onFileDragLeave" | "onFileDrop" | "onMouseEnter" | "onMouseMove" |
    "onMouseLeave" | "onMouseUp" | "onContextMenu" | "onFocusIn" | "onFocusOut" | "onAccessibilityAction" |
    "desktop" | "macos" | "ref">;
  export interface ViewProps extends CommonProps {
    copyText?: string;
    sharedElement?: string;
    ios?: IOSProps;
    onSelectionChange?: (event: TextSelectionEvent) => void;
    selectable?: boolean;
    macos?: { backdrop?: MacOsBackdrop | null };
    desktop?: {
      windowDrag?: boolean;
      windowControl?: "minimize" | "maximize" | "close";
      windowResize?: "top" | "bottom" | "left" | "right" | "topLeft" | "topRight" | "bottomLeft" | "bottomRight";
    };
    children?: JSX.Element | (() => JSX.Element) | readonly (JSX.Element | (() => JSX.Element))[];
  }
  export interface TextMetrics {
    width: number;
    fontBoundingBoxAscent: number;
    fontBoundingBoxDescent: number;
  }
  export interface CanvasSize { width: number; height: number }
  export interface CanvasProps extends ViewProps {
    draw: (cx: CanvasRenderingContext2D, size: CanvasSize) => void;
  }
  export type CanvasNumber = number | AnimatedNode;
  export interface CanvasPath {
    closePath(): void;
    moveTo(x: CanvasNumber, y: CanvasNumber): void;
    lineTo(x: CanvasNumber, y: CanvasNumber): void;
    quadraticCurveTo(cx: CanvasNumber, cy: CanvasNumber, x: CanvasNumber, y: CanvasNumber): void;
    bezierCurveTo(cx1: CanvasNumber, cy1: CanvasNumber, cx2: CanvasNumber, cy2: CanvasNumber, x: CanvasNumber, y: CanvasNumber): void;
    rect(x: CanvasNumber, y: CanvasNumber, w: CanvasNumber, h: CanvasNumber): void;
    arc(x: CanvasNumber, y: CanvasNumber, radius: CanvasNumber, start: CanvasNumber, end: CanvasNumber, counterclockwise?: boolean): void;
    ellipse(x: CanvasNumber, y: CanvasNumber, radiusX: CanvasNumber, radiusY: CanvasNumber, rotation: CanvasNumber, startAngle: CanvasNumber, endAngle: CanvasNumber, counterclockwise?: boolean): void;
    arcTo(x1: CanvasNumber, y1: CanvasNumber, x2: CanvasNumber, y2: CanvasNumber, radius: CanvasNumber): void;
    roundRect(x: CanvasNumber, y: CanvasNumber, width: CanvasNumber, height: CanvasNumber, radii?: CanvasNumber | CanvasNumber[]): void;
  }
  export interface ImageEncodeOptions { type?: string; scale?: number }
  export class OffscreenCanvas {
    constructor(width: number, height: number);
    readonly width: number;
    readonly height: number;
    getContext(id: "2d"): CanvasRenderingContext2D;
    getContext(id: string): CanvasRenderingContext2D | null;
    convertToBlob(options?: ImageEncodeOptions): Promise<Blob>;
  }
  export class Path2D {
    constructor(path?: string | Path2D);
    addPath(path: Path2D): void;
  }
  export interface Path2D extends CanvasPath {}
  export class CanvasGradient {
    private constructor();
    addColorStop(offset: number, color: string): void;
  }
  export class CanvasRenderingContext2D { private constructor(); }
  export interface CanvasRenderingContext2D extends CanvasPath {
    readonly canvas: CanvasSize & { getContext(id: "2d"): CanvasRenderingContext2D };
    fillStyle: string | number | CanvasGradient;
    strokeStyle: string | number | CanvasGradient;
    globalAlpha: CanvasNumber;
    lineWidth: CanvasNumber;
    lineDashOffset: number;
    setLineDash(segments: number[]): void;
    getLineDash(): number[];
    font: string;
    textAlign: "start" | "end" | "left" | "center" | "right";
    textBaseline: "alphabetic" | "top" | "hanging" | "middle" | "ideographic" | "bottom";
    measureText(text: string): TextMetrics;
    drawImage(image: string | ImageAsset, ...args: CanvasNumber[]): void;
    fillText(text: string, x: CanvasNumber, y: CanvasNumber, maxWidth?: number): void;
    strokeText(text: string, x: CanvasNumber, y: CanvasNumber, maxWidth?: number): void;
    lineCap: "butt" | "round" | "square";
    lineJoin: "miter" | "round" | "bevel";
    miterLimit: CanvasNumber;
    save(): void;
    restore(): void;
    beginPath(): void;
    fill(path?: Path2D | "nonzero" | "evenodd", rule?: "nonzero" | "evenodd"): void;
    stroke(path?: Path2D): void;
    clip(path?: Path2D | "nonzero" | "evenodd", rule?: "nonzero" | "evenodd"): void;
    isPointInPath(x: number, y: number, rule?: "nonzero" | "evenodd"): boolean;
    isPointInPath(path: Path2D, x: number, y: number, rule?: "nonzero" | "evenodd"): boolean;
    isPointInStroke(x: number, y: number): boolean;
    isPointInStroke(path: Path2D, x: number, y: number): boolean;
    fillRect(x: CanvasNumber, y: CanvasNumber, w: CanvasNumber, h: CanvasNumber): void;
    strokeRect(x: CanvasNumber, y: CanvasNumber, w: CanvasNumber, h: CanvasNumber): void;
    clearRect(x: CanvasNumber, y: CanvasNumber, w: CanvasNumber, h: CanvasNumber): void;
    translate(x: CanvasNumber, y: CanvasNumber): void;
    scale(x: CanvasNumber, y: CanvasNumber): void;
    rotate(angle: CanvasNumber): void;
    transform(a: CanvasNumber, b: CanvasNumber, c: CanvasNumber, d: CanvasNumber, e: CanvasNumber, f: CanvasNumber): void;
    setTransform(a: CanvasNumber, b: CanvasNumber, c: CanvasNumber, d: CanvasNumber, e: CanvasNumber, f: CanvasNumber): void;
    resetTransform(): void;
    createLinearGradient(x0: CanvasNumber, y0: CanvasNumber, x1: CanvasNumber, y1: CanvasNumber): CanvasGradient;
    createConicGradient(startAngle:number, x:number, y:number): CanvasGradient;
    createRadialGradient(x0: CanvasNumber, y0: CanvasNumber, r0: CanvasNumber, x1: CanvasNumber, y1: CanvasNumber, r1: CanvasNumber): CanvasGradient;
  }
  export type ShaderUniform = number | string | readonly ShaderUniform[];
  export interface ShaderHostProps {
    uniforms?: Readonly<Record<string, ShaderUniform | AnimatedNode>>;
    paused?: boolean;
  }
  export interface ShaderEffectHostProps {
    progress?: number | AnimatedNode;
    maxSampleOffset?: number;
  }
  export interface ScreenEffectProps extends ShaderHostProps, ShaderEffectHostProps {
    source?: string;
  }
  export interface ShaderEffectProps extends ViewProps, ScreenEffectProps {
    onReady?: () => void;
  }
  export interface ShaderTransitionHostProps {
    value?: string | number | boolean;
    duration?: number;
    fallback?: "fade" | "none";
    maxSampleOffset?: number;
  }
  export interface ScreenTransitionProps extends ShaderHostProps, ShaderTransitionHostProps {
    source?: string;
  }
  export interface ShaderTransitionProps extends ViewProps, ScreenTransitionProps {}
  export interface ShaderProps extends ViewProps, ShaderHostProps {
    source: string;
    /** Fraction of the device scale used for drawing, independent of layout. */
    renderScale?: number;
    /** The device refused the current fill pipeline. */
    onError?: (event: {message:string}) => void;
    /** Once when the current source first draws. */
    onReady?: () => void;
  }
  export type NativeEventHandlers<E> = {
    [K in keyof E & string as `on${Capitalize<K>}`]?: (data: E[K]) => void;
  };
  export interface NativeComponentSpec<P, E = {}> {
    props: readonly (keyof P & string)[];
    events?: readonly (keyof E & string)[];
  }
  export interface NativeComponentRef extends ViewRef {
    command(name: string, args?: unknown): void;
  }
  export type NativeComponentProps<P, E = {}> = Omit<ViewProps, "children" | "ref"> & {
    ref?: Ref<NativeComponentRef>;
  } & RendererProps<P> & NativeEventHandlers<E>;
  export type GpuViewProps<P, E = {}> = ViewProps & RendererProps<P> & NativeEventHandlers<E>;
  type RendererProps<P> = {
    [K in keyof P]: NonNullable<P[K]> extends number ? P[K] | AnimatedNode : P[K];
  };
  type TextValue = string | number | null | undefined;
  type TextChild = TextValue | JSX.Element | (() => TextValue);
  export interface TextLayoutLine {
    text: string;
    bounds: Measurement["bounds"];
    ascender: number; descender: number; capHeight: number; xHeight: number;
  }
  export interface TextProps extends CommonProps<TextStyle, TextRef> {
    allowFontScaling?: boolean;
    maxFontSizeMultiplier?: number;
    adjustsFontSizeToFit?: boolean;
    minimumFontScale?: number;
    onTextLayout?: (event: { lines: TextLayoutLine[] }) => void;
    children?: TextChild | readonly TextChild[];
  }
  export interface UnreadFile { name: string; type: string; size: number }
  export interface PasteEvent {
    text: string;
    html: string;
    files: File[];
    tooLarge: UnreadFile[];
    uris: string[];
  }
  export type AutoComplete = "off" | "username" | "password" | "current-password" | "new-password" | "one-time-code" | "sms-otp" | "email" | "tel" | "name" | "given-name" | "family-name" | "additional-name" | "nickname" | "organization" | "street-address" | "address-line1" | "address-line2" | "address-level1" | "address-level2" | "postal-code" | "country" | "cc-number" | "cc-exp" | "cc-csc" | "cc-name" | "url" | "birthdate-full";
  export type TextContentType = "none" | "username" | "password" | "newPassword" | "oneTimeCode" | "emailAddress" | "telephoneNumber" | "name" | "givenName" | "middleName" | "familyName" | "nickname" | "organizationName" | "fullStreetAddress" | "streetAddressLine1" | "streetAddressLine2" | "addressCity" | "addressState" | "postalCode" | "countryName" | "creditCardNumber" | "creditCardExpiration" | "creditCardSecurityCode" | "creditCardName" | "URL" | "birthdate";
  export interface IOSInputProps { keyboardAppearance?: "default" | "dark" | "light"; inputAccessoryViewID?: string; textContentType?: TextContentType }
  export interface CaretEvent { bounds: Measurement["bounds"]; pageBounds: Measurement["bounds"] }
  export interface InputProps extends CommonProps<InputStyle, InputRef> {
    allowFontScaling?: boolean;
    maxFontSizeMultiplier?: number;
    onKeyPress?: (event:{key:string})=>void;
    onSelectionChange?: (event:{start:number;end:number})=>void;
    onCaretMove?: (event:CaretEvent)=>void;
    ios?: IOSInputProps;
    masked?:boolean;
    caret?:boolean;
    selectTextOnFocus?:boolean;
    selectedRange?:{ start:number; end:number };
    autoComplete?: AutoComplete;
    scrollbar?: boolean | import("nsh/base").ScrollbarTheme;
    multiline?: boolean;
    autoCorrect?: boolean;
    /** Keyboard hints for platforms with a configurable software keyboard. */
    autoCapitalize?: "none" | "sentences" | "words" | "characters";
    keyboardType?: "default" | "number-pad" | "decimal-pad" | "numeric" | "numbers-and-punctuation" | "email-address" | "phone-pad" | "url";
    returnKeyType?: "default" | "done" | "go" | "next" | "search" | "send";
    onContentSizeChange?: (event: {size: Size}) => void;
    onPaste?: (event: PasteEvent) => void;
    pasteBehavior?: "insert" | "report";
    pasteMaxSize?: number;
    value?: string;
    placeholder?: string;
    maxLength?: number;
    readonly?: boolean;
    onCompositionChange?: (event: { composing: boolean; text: string }) => void;
    onChange?: InputChangeHandler;
    onInputChange?: InputChangeHandler;
  }
  export interface ScrollLifecycle {
    scrollEventThrottle?: number;
    scrollable?: boolean;
    bounces?: boolean;
    scrollsToTop?: boolean;
    pagingEnabled?: boolean;
    snapToInterval?: number;
    snapToAlignment?: "start" | "center" | "end";
    snapToOffsets?: readonly number[];
    decelerationRate?: "normal" | "fast" | number;
    disableIntervalMomentum?: boolean;
    smoothWheel?: boolean;
    wheelLineHeight?: number;
    contentOffset?: Partial<Point>;
    contentInset?: Partial<Record<"top" | "right" | "bottom" | "left", number>>;
    scrollbarInset?: Partial<Record<"top" | "right" | "bottom" | "left", number>>;
    keyboardShouldPersistTaps?: "never" | "always" | "handled" | boolean;
    keyboardDismissMode?: "none" | "on-drag" | "interactive";
    onScrollDragStart?: (event:{offset:Point}) => void;
    onScrollDragEnd?: (event:{offset:Point}) => void;
    onMomentumStart?: (event:{offset:Point}) => void;
    onMomentumEnd?: (event:{offset:Point}) => void;
    onScrollEnd?: (event:{offset:Point}) => void;
    onRefresh?: () => void;
    refreshing?: boolean;
    refreshIndicator?: { height: number };
    pullValue?: AnimatedValue;
    scrollValue?: AnimatedValue;
  }
  type ScrollListener = (event: ScrollEvent) => void;
  export interface ScrollProps<Handler = ScrollListener | ScrollHandler> extends CommonProps<ViewStyle, ScrollRef>, ScrollLifecycle {
    horizontal?: boolean;
    scrollbar?: boolean | import("nsh/base").ScrollbarTheme;
    children?: JSX.Element;
    zoomable?: boolean;
    bouncesZoom?: boolean;
    centerContent?: boolean;
    minimumZoomScale?: number;
    maximumZoomScale?: number;
    zoomScale?: number;
    contentStyle?: StyleProp<ViewStyle>;
    contentClass?: string;
    onScroll?: Handler;
  }
  export interface VideoRef extends ViewRef { seek(seconds:number):void; }
  export type AudioSession = "default" | "playback" | "mixWithOthers";
  export interface PixelSize { width:number; height:number; }
  export interface VideoHostProps {
    poster?:string; paused?:boolean; muted?:boolean; controls?:boolean; repeat?:boolean;
    volume?:number; rate?:number; progressUpdateInterval?:number; audioSession?:AudioSession;
    onLoadStart?:()=>void;
    onLoad?:(event:{duration:number;size:PixelSize})=>void;
    onProgress?:(event:{currentTime:number;duration:number})=>void;
    onBuffer?:(event:{isBuffering:boolean})=>void;
    onEnd?:()=>void;
    onError?:(event:{message:string;code?:string})=>void;
  }
  export interface VideoProps extends Omit<ViewProps,"children"|"ref">, VideoHostProps {
    ref?: VideoRef | ((view:VideoRef)=>void);
    src:string;
  }
  export type WebInput = {type:"click";x:number;y:number} | {type:"text";text:string} |
    {type:"key";key:"Enter"|"Tab"|"Escape"|"Backspace"};
  export interface WebViewRef extends ViewRef {
    reload():void; goBack():void; goForward():void; stopLoading():void;
    sendInput(input:WebInput):void;
    load(options:{src:string; headers?:Record<string,string>}):void;
    injectJavaScript(script:string):void;
    postMessage(data:string):void;
    evaluate(script:string, options?:{timeout?:number}):Promise<{value:unknown}>;
  }
  export interface WebViewProps extends Omit<ViewProps,"children"|"ref"|"onLoad"|"onError"> {
    ref?: WebViewRef | ((view:WebViewRef)=>void);
    html?:string; src?:string; baseUrl?:string; allowOrigin?:string;
    injectedJavaScript?:string; injectedJavaScriptBeforeContentLoaded?:string;
    userAgent?:string; javaScriptEnabled?:boolean; incognito?:boolean; scrollable?:boolean; zoomable?:boolean;
    ios?:IOSProps & {allowsBackForwardNavigationGestures?:boolean};
    onLoadStart?:(event:WebNavigation)=>void;
    onNavigationStateChange?:(event:WebNavigation)=>void;
    onLoad?:(event:WebNavigation)=>void;
    onMessage?:(event:{data:string})=>void;
    onDownload?:(event:WebViewDownload)=>void;
    onError?:(event:{code?:string;message:string})=>void;
  }
  export interface WebViewDownload {
    state:"started"|"finished"|"failed"|"cancelled"; id:string; url:string; filename:string; path:string;
    source:"transfer"|"request"|"page"|"none"; bytes?:number; message?:string; code?:string;
    reason?:"app"|"timeout"|"teardown"|"noListener";
  }
  export interface WebNavigation {
    url:string; title:string; loading:boolean; canGoBack:boolean; canGoForward:boolean;
  }
  export namespace WebView {
    function available(): Promise<boolean>;
    function inputAvailable(): Promise<boolean>;
    function evaluateAvailable(): Promise<boolean>;
  }
  export interface ImageAsset {
    url: string;
    size: { width: number; height: number };
    scales?: number[];
  }
  export namespace Image {
    function getSize(src: string | ImageAsset): Promise<Size>;
    function prefetch(src: string | ImageAsset): Promise<void>;
  }
  export interface ImageProps extends CommonProps<ImageStyle, ImageRef> {
    src: string | ImageAsset | undefined;
    placeholder?: string | ImageAsset;
    blurRadius?: number;
    fadeDuration?: number;
    onLoadStart?: () => void;
    onLoad?: (event:{size:{width:number;height:number}}) => void;
    onError?: (event:{message:string;code?:string}) => void;
    onLoadEnd?: () => void;
    onProgress?: (event:{loaded:number;total:number}) => void;
    fit?: "contain" | "cover" | "fill";
  }
  export interface OverlayProps extends CommonProps<ViewStyle, OverlayRef> {
    anchor?: NodeRef | Point | Measurement["bounds"];
    placement?: "top" | "bottom" | "left" | "right";
    align?: "start" | "center" | "end";
    offset?: number;
    margin?: number;
    onPosition?: (event: {placement: "top" | "bottom" | "left" | "right"; bounds: Measurement["bounds"]; available: Size}) => void;
    onPressOutside?: (event: {pagePosition: Point}) => void;
    onCancel?: () => void;
    children?: JSX.Element;
  }
  export interface IfProps<T = unknown> {
    when: T;
    else?: JSX.Element;
    children?: JSX.Element | ((value: Accessor<NonNullable<T>>) => JSX.Element);
  }
  export interface EachProps<T> {
    of: readonly T[];
    key?: (item: T, index: number) => string | number;
    children: (item: T, index: number) => JSX.Element;
  }
  export type ListSource<T> = readonly T[] | { readonly length: number; at(index: number): T; spliceFrom?(previous: ListSource<T>): readonly [number, number, number] | undefined };
  export interface ViewToken<T> {
    index: number;
    item: T;
    key: string | number;
    isViewable: boolean;
  }
  export type ListContentStyle = Pick<ViewStyle, "padding" | "paddingHorizontal" | "paddingVertical" |
    "paddingLeft" | "paddingRight" | "paddingTop" | "paddingBottom" | "gap" | "rowGap" | "columnGap" | "alignItems">;
  export type ListSlot = (() => JSX.Element) | JSX.Element;
  export type ListProps<T, Source extends ListSource<T> = ListSource<T>, Handler = ScrollListener | ScrollHandler> = CommonProps<ViewStyle, ListRef> & ScrollLifecycle & (
    { of: Source; each?: never } | { each: Source; of?: never }
  ) & {
    selectable?: boolean;
    onSelectionChange?: (event: TextSelectionEvent) => void;
    scrollbar?: boolean | import("nsh/base").ScrollbarTheme;
    contentStyle?: StyleProp<ListContentStyle>;
    contentClass?: string;
    header?: ListSlot;
    footer?: ListSlot;
    empty?: ListSlot;
    separator?: ListSlot;
    horizontal?: boolean;
    viewport?: "own" | "parent";
    inverted?: boolean;
    numColumns?: number;
    stickyHeaderIndices?: readonly number[];
    stickyHeaderOffset?: number | AnimatedValue;
    itemHeight?: number;
    estimatedItemSize?: number;
    alignment?: "top" | "bottom";
    maintainVisibleContentPosition?: { autoscrollToBottomThreshold?: number; animated?: boolean };
    initialScrollAtEnd?: boolean;
    initialScrollIndex?: number;
    keyExtractor?: (item: T, index: number) => string | number;
    viewabilityConfig?: {itemVisibleThreshold?: number; viewAreaCoverageThreshold?: number; minimumViewTime?: number};
    onContentSizeChange?: (event: {size: Size}) => void;
    onPrefetch?: (event: {first: number; last: number}) => void;
    onViewableItemsChange?: (info: {viewableItems: ViewToken<T>[]; changed: ViewToken<T>[]}) => void;
    onLoadMoreAtStart?: () => void;
    onLoadMore?: () => void;
    loadMoreAtStartThreshold?: number;
    loadMoreThreshold?: number;
    overscan?: number;
    onScroll?: Handler;
    /** Accessors follow the current item when a native row is recycled. */
    children: (item: Accessor<T>, index: Accessor<number>) => JSX.Element;
  }

  export namespace JSX {
    type Element = NodeId | boolean | null | undefined | readonly Element[];
    interface ElementChildrenAttribute { children: {}; }
    interface IntrinsicElements {}
  }

  export function signal<T = unknown>(): Signal<T | undefined>;
  // Contextually type inline event handlers before the legacy overload.
  export function Scroll(props: ScrollProps<ScrollListener>): JSX.Element;
  export function List<T>(props: ListProps<T, readonly T[], ScrollListener>): JSX.Element;
  export function List<T>(props: ListProps<T, ListSource<T>, ScrollListener>): JSX.Element;
  // Prefer array element inference over Array.at's out-of-range undefined.
  export function List<T>(props: ListProps<T, readonly T[]>): JSX.Element;
  export type HostValue = null | boolean | number | string | HostValue[] | { [key: string]: HostValue };
  export type HostParams = { readonly [key: string]: HostValue };
  export interface Host {
    readonly params: HostParams;
    available(): boolean;
    on<T = HostValue>(name: string, listener: (data: T) => void): () => void;
    call<T = HostValue>(name: string, data?: unknown, options?: { timeout?: number }): Promise<T>;
    post(name: string, data?: unknown): void;
  }
  export const host: Host;
  export interface KeyBindingOptions {
    when?: "always" | "notEditing";
    scope?: "window" | "app";
    repeat?: boolean;
    passThrough?: boolean;
    forFocus?: boolean;
    overFocused?: boolean | "pointer";
  }
  export interface KeymapSection {
    context?: string;
    bindings: Record<string, string | [string, unknown] | null>;
  }
  export interface ActionEvent {
    action: string;
    args?: any;
    keystroke: string;
  }
  export interface Keymap {
    bind(keystroke: string, action: string | null, options?: { context?: string }): void;
    load(table: string | KeymapSection[]): void;
    onAction(name: string, handler: (e: ActionEvent) => void): () => void;
    keystrokesFor(name: string): string[];
    bind(keystroke: string, handler: (e: { keystroke: string }) => void, options?: KeyBindingOptions): () => void;
    bind(bindings: Record<string, (e: { keystroke: string }) => void>, options?: KeyBindingOptions): () => void;
    label(keystroke: string): string;
  }
  export const keymap: Keymap;
  export interface OpenUrlResult { opened: boolean }
  export type OS = "ios" | "android" | "macos" | "windows" | "linux" | "web";
  export interface PlatformSelectSpec<T> {
    ios?: T; android?: T; macos?: T; windows?: T; linux?: T; web?: T;
    mobile?: T; desktop?: T; native?: T; default?: T;
    [platform: string]: T | undefined;
  }
  export interface PlatformInfo {
    readonly name: OS | (string & {});
    readonly os: OS;
    readonly version: string;
    readonly idiom: "phone" | "pad" | "mac" | "tv" | "desktop" | "terminal";
    readonly desktop: boolean;
    readonly catalyst: boolean;
    select<T>(spec: PlatformSelectSpec<T>): T | undefined;
  }
  export const platform: PlatformInfo;
  export interface PickFileFilter { name: string; extensions: string[] }
  export interface PickFilesOptions {
    multiple?: boolean; limit?: number; maxSize?: number; filters?: PickFileFilter[];
  }
  export type PickFormat = "compatible" | "current";
  export interface PickImagesOptions {
    multiple?: boolean; limit?: number; maxDimension?: number; quality?: number; format?: PickFormat;
  }
  export interface PickedFile {
    file: File | null; name: string; type: string; size: number; status: "read" | "tooLarge";
  }
  export interface PickedImage { file: File; size: Size }
  export const Keyboard: { dismiss(): void };
  export const Picker: {
    pickFiles(options?: PickFilesOptions): Promise<PickedFile[]>;
    pickImages(options?: PickImagesOptions): Promise<PickedImage[]>;
  };
  export interface ClipboardImage { url: string; size: Size }
  export interface ClipboardItem { text: string; html?: string }
  export type ClipboardWrite = "written" | "failed" | "requested";
  export type NotificationPermission = "default" | "granted" | "denied" | "unavailable";
  export interface ShowNotificationOptions {
    id: string; title: string; body?: string; silent?: boolean; sound?: string;
  }
  export interface NotificationPress { id: string }
  export const Notifications: {
    permission(): Promise<NotificationPermission>;
    requestPermission(): Promise<NotificationPermission>;
    show(options: ShowNotificationOptions): Promise<boolean>;
    close(id: string): Promise<void>;
    closeAll(): Promise<void>;
    setBadge(count: number): Promise<void>;
    on(event: "press", listener: (press: NotificationPress) => void): () => void;
  };
  export interface UrlSchemeOpen { url: string }
  export interface UrlSchemeChange { url: string; reason: "back" | "forward" | "address" }
  export interface SetUrlOptions { history?: "replace" | "push" }
  export const UrlScheme: {
    on(event: "open", listener: (open: UrlSchemeOpen) => void): () => void;
    on(event: "change", listener: (change: UrlSchemeChange) => void): () => void;
    url(): string | null;
    setUrl(url: string, options?: SetUrlOptions): void;
  };
  export const Clipboard: {
    writeText(text: string): Promise<ClipboardWrite>;
    write(item: ClipboardItem): Promise<ClipboardWrite>;
    readText(): Promise<string>;
    hasText(): Promise<boolean>;
    writeImage(src: string): Promise<void>;
    hasImage(): Promise<boolean>;
    readImage(): Promise<ClipboardImage | null>;
    readFiles(): Promise<string[]>;
  };
  export interface StorageChangeEvent {
    key: string | null;
    value: string | null;
  }
  export const Storage: {
    on(event: "change", listener: (change: StorageChangeEvent) => void): () => void;
    getItem(key: string): Promise<string | null>;
    setItem(key: string, value: string): Promise<void>;
    removeItem(key: string): Promise<void>;
    keys(): Promise<string[]>;
    clear(): Promise<void>;
  };
  export type AudioErrorCode = "not-allowed" | "network" | "decode" | "not-supported"
    | "quota-exceeded" | "unavailable" | "failed";
  export interface SoundOptions { volume?: number; rate?: number }
  export class Sound {
    private constructor();
    static available(): Promise<boolean>;
    static load(src: string | Uint8Array): Promise<Sound>;
    readonly duration: number;
    play(options?: SoundOptions): void;
    stop(): void;
    dispose(): void;
  }
  export class AudioPlayer {
    constructor(src: string, options?: SoundOptions & {loop?: boolean});
    static available(): Promise<boolean>;
    on(event: "load", listener: (value: {duration: number}) => void): () => void;
    on(event: "progress", listener: (value: {currentTime: number; duration: number}) => void): () => void;
    on(event: "buffer", listener: (value: {buffering: boolean}) => void): () => void;
    on(event: "end", listener: () => void): () => void;
    on(event: "error", listener: (value: {code: AudioErrorCode; message: string}) => void): () => void;
    play(): Promise<void>;
    preload(): void;
    pause(): void;
    seek(seconds: number): void;
    volume: number;
    rate: number;
    loop: boolean;
    readonly currentTime: number;
    readonly duration: number;
    readonly state: "idle" | "loading" | "playing" | "paused" | "ended";
    dispose(): void;
  }
  export function split<T extends object, K extends readonly (keyof T)[]>(props: T, keys: K): [Pick<T, K[number]>, Omit<T, K[number]>];
  export function registerFont(source: string | Uint8Array): Promise<RegisteredFont>;
  export function appInfo(): AppInfo;
  export function inputModality(): InputModality | null;
  export function fpsEnabled(): boolean;
  export function perfStats(): PerfStats | null;
  export function setFpsEnabled(enabled: boolean): void;
  export function setFpsMode(mode: FpsMode): void;
  export function announce(message: string): void;
  export function setAccessibilityFocus(node: NodeRef): void;
  export function reduceMotion(): boolean;
  export function screenReaderEnabled(): boolean;
  export function openUrl(url: string): Promise<OpenUrlResult>;
  export function nativeModule<T extends object = Record<string, unknown>>(specifier: string): T;
  export function setSnapToWindowMargin(points: number): void;
  export function horizontalSizeClass(): SizeClass;
  export function verticalSizeClass(): SizeClass;
  export function lifecycle(): "active" | "inactive" | "background";
  export function accentColor(): string | null;
  export function wakeCount(): number;
  export function network(): NetworkState;
  export function fontScale(): number;
  export function setFontScale(scale: number | "system"): void;
  export function pixelRatio(): number;
  export function safeArea(): Edges;
  export function safeAreaInsets(): Accessor<Edges>;
  export function keyboardFrame(): { height: number; duration: number };
  export function reservedRegions(): readonly ReservedRegion[];
  export function windowSize(): Size;
  export function colorScheme(): ColorScheme;
  export function setColorScheme(scheme: ColorScheme | "system"): void;
  export function token<K extends keyof Tokens>(name: K): Tokens[K];
  export function setTheme(theme: Theme | null): void;
  export function localeSettings(): LocaleSettings;
  export function locale(): string;
  export function signal<T>(initial: T): Signal<T>;
  export function effect(fn: () => void): void;
  export function resource<S, T>(source: ResourceSource<S>, fetcher: (source: S, info: ResourceInfo) => T | Promise<T>, options?: ResourceOptions<T>): Resource<T>;
  export function computed<T>(fn: (previous: T | undefined) => T): Accessor<T>;
  export function ErrorBoundary(props: { fallback: JSX.Element | ((error: unknown, reset: () => void) => JSX.Element); children?: JSX.Element }): JSX.Element;
  export function context<T>(defaultValue: T): Context<T>;
  export function cleanup(fn: () => void): void;
  export function onCleanup(fn: () => void): void;
  export function untracked<T>(fn: () => T): T;
  export function batch<T>(fn: () => T): T;
  export function mount(root: () => JSX.Element): void;
  export function Canvas(props: CanvasProps): JSX.Element;
  export function Shader(props: ShaderProps): JSX.Element;
  export function ShaderEffect(props: ShaderEffectProps): JSX.Element;
  export function ShaderTransition(props: ShaderTransitionProps): JSX.Element;
  export function ScreenEffect(props: ScreenEffectProps): JSX.Element;
  export function ScreenTransition(props: ScreenTransitionProps): JSX.Element;
  export function nativeComponent<P extends object = {}, E extends object = {}>(name: string, spec: NativeComponentSpec<P, E>): Component<NativeComponentProps<P, E>>;
  export function gpuView<P extends object = {}, E extends object = {}>(name: string, spec: NativeComponentSpec<P, E>): Component<GpuViewProps<P, E>>;
  export function shadersAvailable(): boolean;
  export function View(props: ViewProps): JSX.Element;
  export function Text(props: TextProps): JSX.Element;
  export function Input(props: InputProps): JSX.Element;
  export function Scroll(props: ScrollProps): JSX.Element;
  export function Video(props: VideoProps): JSX.Element;
  export function WebView(props: WebViewProps): JSX.Element;
  export function Image(props: ImageProps): JSX.Element;
  export function Overlay(props: OverlayProps): JSX.Element;
  export function If<T>(props: IfProps<T>): JSX.Element;
  export function Each<T>(props: EachProps<T>): JSX.Element;
  export function List<T>(props: ListProps<T>): JSX.Element;
  export function createView(): NodeId;
  export function createText(text?: string): NodeId;
  export function createInput(placeholder?: string): NodeId;
  export function insert(parent: NodeId, child: NodeId, before?: NodeId | null): void;
  export function remove(id: NodeId): void;
  export function deleteNode(id: NodeId): void;
  export function setText(id: NodeId, text: string): void;
  export function setInputValue(id: NodeId, value: string): void;
  export function setInputPlaceholder(id: NodeId, placeholder: string): void;
  export function setInputMaxLength(id: NodeId, length: number): void;
  export function setDisabled(id: NodeId, disabled: boolean): void;
  export function setStyle(id: NodeId, style: StyleProp): void;
  export function setClass(id: NodeId, classes: string): void;
  export function onPress(id: NodeId, handler: () => void): void;
  export function onInputChange(id: NodeId, handler: (value: string) => void): void;
  export const ROOT_ID: 1;
}

declare namespace JSX {
  type Element = import("nsh").JSX.Element;
  interface ElementChildrenAttribute { children: {}; }
  interface IntrinsicElements {}
}
declare module "*.png" { const asset: import("nsh").ImageAsset; export default asset; }
declare module "*.jpg" { const asset: import("nsh").ImageAsset; export default asset; }
declare module "*.jpeg" { const asset: import("nsh").ImageAsset; export default asset; }
declare module "*.gif" { const asset: import("nsh").ImageAsset; export default asset; }
declare module "*.webp" { const asset: import("nsh").ImageAsset; export default asset; }
declare module "*.heic" { const asset: import("nsh").ImageAsset; export default asset; }
declare module "*.svg" { const asset: import("nsh").ImageAsset; export default asset; }
declare module "*.ttf" { const family: string; export default family; }
declare module "*.otf" { const family: string; export default family; }
declare module "*.woff" { const family: string; export default family; }
declare module "*.woff2" { const family: string; export default family; }
declare module "*.caf" { const asset: string; export default asset; }
declare module "*.aif" { const asset: string; export default asset; }
declare module "*.aiff" { const asset: string; export default asset; }
declare module "*.wav" { const asset: string; export default asset; }
declare module "*.m4a" { const asset: string; export default asset; }
declare module "*.aac" { const asset: string; export default asset; }
declare module "*.mp3" { const asset: string; export default asset; }
declare module "*.mp4" { const asset: string; export default asset; }
declare module "*.mov" { const asset: string; export default asset; }
declare module "*.m4v" { const asset: string; export default asset; }
declare module "*.webm" { const asset: string; export default asset; }
declare module "*?url" { const asset: string; export default asset; }

declare module "nsh/base/plot" {
  import type { JSX, Color, Style, ViewProps, TimingConfig, SpringConfig, ComponentHostProps } from "nsh";
  export type RowAccessor<D = any> = string | ((row:D,index:number)=>number | null | undefined);
  export type RowText<D = any> = string | ((row:D,index:number)=>string | null | undefined);
  export type Curve = "linear" | "natural" | "stepAfter";
  export type ValueScale = "y" | "y2";
  export interface LinearScale { type?: "linear"; domain?: readonly [number,number]; reverse?:boolean; }
  export interface BandScale {
    type:"band"; domain?: readonly string[]; reverse?:boolean; paddingInner?:number;
    paddingOuter?:number; maxBandWidth?:number; bandCount?:number; groupPadding?:number;
  }
  export type Scale = LinearScale | BandScale | { type:"point"; reverse?:boolean };
  export interface OrdinalScale { type:"ordinal"; domain?:readonly string[]; range:readonly Color[]; unknown?:Color; }
  export interface SequentialScale {
    type:"sequential"; domain?:readonly [number,number]; range:readonly Color[]; unknown?:Color;
  }
  export interface DivergingScale extends Omit<SequentialScale,"type"> { type:"diverging"; pivot?:number; }
  export type ColorScale = OrdinalScale | SequentialScale | DivergingScale;
  export interface CellProps<D = any> extends MarkProps {
    x?:RowText<D>; y?:RowText<D>; value?:RowAccessor<D>; color?:RowText<D>;
    label?:RowText<D>; labelClass?:string; labelStyle?:Style; hoverCellClass?:string; hoverCellStyle?:Style;
    inactiveOpacity?:number; stagger?:number; cornerRadii?:CornerRadii;
  }
  export function Cell<D = any>(props:CellProps<D>):JSX.Element;
  export interface SankeyLink { source:number; target:number; value:number; }
  export type SankeyLinks = readonly SankeyLink[];
  export type SankeyAlign = "left"|"right"|"center"|"justify";
  export type SankeyValueScale = "linear"|"sqrt";
  export type SankeyLinkClass = RowClass<SankeyLink>;
  export type SankeyValueLabel<D = any> = (row:D,value:number)=>string;
  export interface SankeyProps<D = any> extends ComponentHostProps {
    testID?:string; links:SankeyLinks; nodeWidth?:number; nodePadding?:number; nodeAlign?:SankeyAlign;
    iterations?:number; valueScale?:SankeyValueScale; minLinkWidth?:number; nodeCornerRadius?:number;
    nodeClass?:RowClass<D>; nodeStyle?:PaintStyle; linkClass?:SankeyLinkClass; linkStyle?:PaintStyle;
    linkBackgroundClass?:SankeyLinkClass; linkBackgroundStyle?:Style; hoverDim?:number;
    nodeLabel?:RowText<D>; valueLabel?:SankeyValueLabel<D>; nodeLabelClass?:string; nodeLabelStyle?:Style;
    valueLabelClass?:string; valueLabelStyle?:Style;
  }
  export function Sankey<D = any>(props:SankeyProps<D>):JSX.Element;
  export type TreemapPadding = number | readonly number[];
  export type TreemapSort = "value" | "data";
  export type TreemapLabelPlacement = "start" | "center";
  export type TreemapValueLabel<D = any> = (row:D,value:number)=>string;
  export interface TreemapProps<D = any> extends Omit<ComponentHostProps,"hoverStyle"> {
    testID?:string; id?:RowText<D>; parent?:RowText<D>; value?:RowAccessor<D>; sort?:TreemapSort; ratio?:number;
    paddingInner?:TreemapPadding; paddingOuter?:TreemapPadding; paddingTop?:TreemapPadding; cornerRadii?:CornerRadii;
    color?:RowText<D>; colorValue?:RowAccessor<D>; leafClass?:RowClass<D>; leafStyle?:PaintStyle;
    groupClass?:RowClass<D>; groupStyle?:PaintStyle; inactiveOpacity?:number; stagger?:number;
    label?:RowText<D>; valueLabel?:TreemapValueLabel<D>; labelPlacement?:TreemapLabelPlacement;
    labelClass?:string; labelStyle?:Style; valueLabelClass?:string; valueLabelStyle?:Style;
    groupLabel?:RowText<D>; groupLabelClass?:string; groupLabelStyle?:Style; hoverClass?:string; hoverStyle?:Style;
  }
  export function Treemap<D = any>(props:TreemapProps<D>):JSX.Element;
  export interface PlotMotion {
    appear?:TimingConfig; enter?:TimingConfig; exit?:TimingConfig; update?:TimingConfig;
    pointer?:Omit<SpringConfig,"toValue">;
  }
  export interface PaintStyle extends Style {
    strokeLinecap?:"butt"|"round"|"square"; strokeLinejoin?:"miter"|"round"|"bevel";
  }
  export interface MarkProps extends ComponentHostProps { testID?:string; class?:string; className?:string; style?:PaintStyle; }
  export type AppearKey = string | number;
  export interface PlotAppearScopeProps extends ComponentHostProps, Pick<ViewProps,"children"> {
    id?:AppearKey;
  }
  export function PlotAppearScope(props:PlotAppearScopeProps):JSX.Element;
  export interface PlotProps<D = any> extends Omit<MarkProps,"focusStyle"> {
    data:readonly D[]; x?:RowAccessor<D>; y?:RowAccessor<D>;
    xScale?:Scale; yScale?:Scale; y2Scale?:LinearScale; alignTicks?:boolean; colorScale?:ColorScale;
    interactive?:boolean; accessibilityLabel?:string; accessibilityValue?:ViewProps["accessibilityValue"];
    focusStyle?:Style; motion?:PlotMotion; appearGeneration?:AppearKey;
    crossLineClass?:string; crossLineStyle?:Style; dotClass?:string; dotStyle?:Style;
    tooltipContent?:JSX.Element; tooltipPlacement?:"pointer"|"top"; tooltipOffset?:number;
    onHoverChange?:(event:{index:number|null})=>void; children?:JSX.Element;
  }
  export function Plot<D = any>(props:PlotProps<D>):JSX.Element;
  export interface SeriesProps<D = any> extends MarkProps {
    data?:readonly D[]; x?:RowAccessor<D>; scale?:ValueScale; color?:RowText<D>; curve?:Curve;
    hoverDotClass?:string; hoverDotStyle?:Style;
  }
  export interface LineProps<D = any> extends SeriesProps<D> {
    y?:RowAccessor<D>; dot?:boolean; dotClass?:string; dotStyle?:Style;
  }
  export function Line<D = any>(props:LineProps<D>):JSX.Element;
  export interface AreaProps<D = any> extends SeriesProps<D> {
    y1?:RowAccessor<D>; y0?:RowAccessor<D>|number; backgroundClass?:string; backgroundStyle?:Style;
  }
  export function Area<D = any>(props:AreaProps<D>):JSX.Element;
  export type CornerRadii = number | {topLeft?:number; topRight?:number; bottomLeft?:number; bottomRight?:number};
  export interface BarProps<D = any> extends MarkProps {
    value?:RowAccessor<D>; base?:RowAccessor<D>|number; stack?:string; scale?:ValueScale; color?:RowText<D>;
    label?:RowText<D>; labelClass?:string; labelStyle?:Style; backgroundClass?:string; backgroundStyle?:Style;
    cornerRadii?:CornerRadii; stagger?:number; inactiveOpacity?:number;
  }
  export function Bar<D = any>(props:BarProps<D>):JSX.Element;
  export interface ArcProps extends MarkProps {
    startAngle?:number; endAngle?:number; innerRadius?:number|`${number}%`;
    outerRadius?:number|`${number}%`; cornerRadius?:number;
  }
  export interface RuleProps<D = any> extends MarkProps {
    value?:RowAccessor<D>; base?:RowAccessor<D>|number; color?:RowText<D>; scale?:ValueScale;
    stagger?:number; inactiveOpacity?:number;
  }
  export function Rule<D = any>(props:RuleProps<D>):JSX.Element;
  export interface RadiusScale { type:"sqrt"; domain?:readonly [number,number]; range:readonly [number,number]; }
  export interface DotProps<D = any> extends Omit<RuleProps<D>,"base"> {
    r?:number|RowAccessor<D>; rScale?:RadiusScale; hitRadius?:number;
    hoverDotClass?:string; hoverDotStyle?:Style;
  }
  export function Dot<D = any>(props:DotProps<D>):JSX.Element;
  export interface RadialGridProps extends Omit<ArcProps,"cornerRadius"> {
    rings?:readonly number[]; spokes?:boolean; circular?:boolean;
  }
  export function RadialGrid(props:RadialGridProps):JSX.Element;
  export interface RadialLineProps<D = any> extends Omit<ArcProps,"cornerRadius"> {
    radius?:RowAccessor<D>; angle?:RowAccessor<D>; curve?:Curve; closed?:boolean;
    dot?:boolean; dotClass?:string; dotStyle?:Style; hoverDotClass?:string; hoverDotStyle?:Style;
    backgroundClass?:string; backgroundStyle?:Style;
  }
  export function RadialLine<D = any>(props:RadialLineProps<D>):JSX.Element;
  export interface GridProps extends MarkProps {
    x?:readonly number[]; y?:readonly number[]; scale?:ValueScale; ticks?:number;
  }
  export function Grid(props:GridProps):JSX.Element;
  export type AxisPlacement = "bottom"|"left"|"top"|"right";
  export type AxisLabelPlacement = "inside"|"outside";
  export interface PlotAxisProps extends ComponentHostProps {
    placement?:AxisPlacement; labelPlacement?:AxisLabelPlacement; scale?:ValueScale;
    ticks?:number; tickValues?:readonly number[]; format?:(value:number,index:number)=>string;
    labelClass?:string; labelStyle?:Style; tickClass?:string; tickStyle?:Style;
    lineClass?:string; lineStyle?:Style;
  }
  export function PlotAxis(props:PlotAxisProps):JSX.Element;
  export interface PlotText {
    x:number; y:number; text:string; align?:"left"|"center"|"right"; class?:string; style?:Style;
  }
  export interface PlotLabelProps extends MarkProps { texts:readonly PlotText[]; scale?:ValueScale; }
  export function PlotLabel(props:PlotLabelProps):JSX.Element;
  export function Arc(props:ArcProps):JSX.Element;
  export type RowClass<D = any> = string | ((row:D,index:number)=>string | undefined);
  export interface PieProps<D = any> extends ArcProps {
    value?:RowAccessor<D>; color?:RowText<D>; padAngle?:number;
    sliceClass?:RowClass<D>; sliceStyle?:PaintStyle; hoverLift?:number; hoverDim?:number;
    label?:RowText<D>; labelClass?:string; labelStyle?:Style; labelGap?:number;
    labelLineClass?:RowClass<D>; labelLineStyle?:PaintStyle;
  }
  export function Pie<D = any>(props:PieProps<D>):JSX.Element;
}

declare module "nsh/base" {
  export type { Edges } from "nsh";
  import type { JSX, Style, ViewProps, NodeRef, ComponentHostProps } from "nsh";
  export interface TerminalRef extends NodeRef {
    write(data:string):void; reset():void; text():Promise<string>; focus():void; clearInput():void;
  }
  export interface TerminalProps extends Omit<ViewProps, "ref"|"children"> {
    ref?: TerminalRef | import("nsh").Signal<TerminalRef|null> | import("nsh").Signal<TerminalRef|undefined> |
      (((ref:TerminalRef)=>void) & {readonly set?:never});
    scrollback?:number; fontFamily?:string; fontSize?:number; lineHeight?:number;
    cursorClass?:string; cursorStyle?:Style; sendComposing?:boolean;
    onData?:(event:{data:string})=>void; onBell?:()=>void;
    onTitleChange?:(event:{title:string})=>void; onResize?:(event:{cols:number;rows:number})=>void;
  }
  export function Terminal(props:TerminalProps): JSX.Element;

  export type DiffLayout = "split" | "unified";
  export type DiffInline = "wordAlt" | "word" | "char" | "none";
  export type DiffIndicators = "bars" | "classic" | "none";
  export type DiffSide = "old" | "new";
  export type DiffExpand = "up" | "down" | "all";
  export interface DiffStats {added:number;deleted:number;hunks:number}
  export interface DiffStatsOptions {ignoreWhitespace?:boolean}
  export interface DiffChange {oldValue:string;newValue:string}
  export interface DiffHunk {
    index:number; file:number; oldStart:number; oldLines:number; newStart:number; newLines:number;
  }
  export interface DiffHunkBounds {
    index:number; bounds:{origin:{x:number;y:number}; size:{width:number;height:number}};
  }
  export interface DiffSeparator {gap:number;lines:number;first:boolean;last:boolean;header?:string}
  export interface DiffLine {side:DiffSide;line:number;number:number;file?:number}
  export interface DiffLineRange {side:DiffSide;start:number;end:number}
  export interface DiffAnnotation {id:string;side:DiffSide;line:number}
  export type DiffViewPart = "side"|"gutter"|"lineNumber"|"lineNumberAdded"|"lineNumberDeleted"|
    "indicatorAdded"|"indicatorDeleted"|"content"|"line"|"lineAdded"|"lineDeleted"|"filler"|
    "wordAdded"|"wordDeleted"|"separator"|"hunkActions"|"lineSelected"|"annotation"|"addAnnotation"|"fileHeader";
  export type DiffViewStyles = Partial<Record<DiffViewPart,import("nsh").TextStyle>>;
  export type DiffViewClasses = Partial<Record<DiffViewPart,string>>;
  export type DiffFileStatus = "added" | "modified" | "deleted" | "renamed" | "copied";
  export interface DiffFile extends DiffStats {
    index:number; path:string; oldPath?:string; status:DiffFileStatus; firstHunk:number; collapsed:boolean; binary:boolean;
  }
  export interface DiffViewRef extends NodeRef {
    files():Promise<DiffFile[]>; scrollToFile(path:string):void;
    toggleFile(path:string):void; collapseFile(path:string):void; expandFile(path:string):void;
    stats():Promise<DiffStats>; hunks():Promise<DiffHunk[]>; hunkBounds():Promise<DiffHunkBounds[]>;
    nextHunk():Promise<number|null>; previousHunk():Promise<number|null>; currentHunk():Promise<number|null>;
    goToHunk(index:number):void; revertHunk(index:number):void; acceptHunk(index:number):void;
    expand(gap:number,direction?:DiffExpand,lines?:number):void; expandAll():void; collapseAll():void;
    lineInfo(side:DiffSide,line:number):Promise<DiffLine|null>;
    selectedLines():Promise<DiffLineRange|null>; setSelectedLines(range?:DiffLineRange|null):void;
    selectedText():Promise<string>; scrollOffset():Promise<{x:number;y:number}>;
    setScrollOffset(offset:{x:number;y:number}):void;
  }
  export interface DiffViewProps extends Omit<ViewProps,"ref"|"children">, DiffStatsOptions {
    ref?: DiffViewRef | import("nsh").Signal<DiffViewRef|null> | import("nsh").Signal<DiffViewRef|undefined> |
      (((ref:DiffViewRef)=>void) & {readonly set?: never});
    softWrap?:boolean; patch?:string; renderFileHeader?:(file:DiffFile)=>JSX.Element; onFileToggle?:(e:{file:DiffFile})=>void;
    oldValue?:string; newValue?:string; layout?:DiffLayout; inline?:DiffInline; indicators?:DiffIndicators;
    contextLines?:number; expandAll?:boolean; lineNumbers?:boolean; background?:boolean;
    fontSize?:number; fontFamily?:string; lineHeight?:number; contentInset?:Partial<Record<"top"|"right"|"bottom"|"left",number>>;
    styles?:DiffViewStyles; classes?:DiffViewClasses; annotations?:DiffAnnotation[]; selectLineOnPress?:boolean;
    renderSeparator?:(separator:DiffSeparator)=>JSX.Element;
    renderHunkActions?:(hunk:DiffHunk)=>JSX.Element;
    renderAnnotation?:(annotation:DiffAnnotation)=>JSX.Element;
    renderAddAnnotation?:(range:DiffLineRange)=>JSX.Element;
    onChange?:(e:{change:DiffChange})=>void;
    onStatsChange?:(e:{stats:DiffStats})=>void;
    onLineNumberPress?:(e:{line:DiffLine})=>void;
    onLineSelectionChange?:(e:{range:DiffLineRange|null})=>void;
    onScroll?:(e:Omit<import("nsh").ScrollEvent,"zoomScale">)=>void;
    onHunkBoundsChange?:(e:{hunkBounds:DiffHunkBounds[]})=>void;
  }
  export function DiffView(props: DiffViewProps): JSX.Element;
  export namespace DiffView {
    function stats(oldValue:string,newValue:string,options?:DiffStatsOptions):DiffStats;
  }

  export interface EditorPosition { line: number; column: number }
  export interface EditorRange { start: EditorPosition; end: EditorPosition }
  export interface RichNodeJSON {
    type: string; text?: string; attrs?: Record<string,unknown>; content?: RichNodeJSON[];
    marks?: {type:string;attrs?:Record<string,unknown>}[];
  }
  export interface RichSelection {
    type: "text" | "node" | "all" | "cell"; kind: "text" | "node" | "all" | "cell"; anchorCell?:number; headCell?:number; anchor: number; head: number; from: number; to: number; empty: boolean;
  }
  export class RichExtension {
    dispose(): void;
    [Symbol.dispose](): void;
    private constructor();
    readonly name:string;
    readonly type:"extension"|"node"|"mark";
    readonly priority:number;
    readonly options: Record<string,any>;
    configure(options?: Record<string,unknown>): RichExtension;
    extend(spec:Partial<RichExtensionConfig>): RichExtension;
  }
  export class RichNodeViewProps {
    dispose(): void;
    [Symbol.dispose](): void;
    private constructor();
    readonly editor: RichEditorSession;
    readonly extension: {name:string; options:Record<string,unknown>};
    readonly node: {readonly type:string; readonly attrs:Record<string,any>; readonly textContent:string};
    readonly selected: boolean;
    getPos(): number | undefined;
    updateAttributes(attrs:Record<string,unknown>): void;
    deleteNode(): void;
  }
  export interface RichExtensionConfig {
    name:string; priority?:number; mark?:Record<string,unknown>;
    addCommands?: (options:Record<string,any>) => Record<string,RichCommand>;
    addInputRules?: (options:Record<string,any>) => RichInputRule[];
    addKeyboardShortcuts?: (options:Record<string,any>) => Record<string,RichCommand>;
    addProseMirrorPlugins?: (options:Record<string,any>) => RichEditorPlugin[];
    addOptions?: () => Record<string,unknown>;
    node?: {
      group?: string; inline?: boolean; atom?: boolean; content?: string;
      attrs?: Record<string,{default?:unknown}>; renderText?: string; toDOM?: unknown[];
      parseDOM?: {tag:string; getAttrs?:Record<string,string>}[];
    };
    addNodeView?: () => (props:RichNodeViewProps) => JSX.Element;
  }
  export function defineExtension(spec:RichExtensionConfig): RichExtension;
  export function richExtension(name:string,options?:Record<string,unknown>): RichExtension;
  export interface RichExtensionClass {
    readonly prototype: Pick<RichExtension,"dispose" | typeof Symbol.dispose>;
    configure(options?: Record<string,unknown> | null): RichExtension;
    extend(spec: Partial<RichExtensionConfig>): RichExtension;
  }
  export const Details: RichExtensionClass;
  export const StarterKit: RichExtensionClass;
  export const Document: RichExtensionClass;
  export const Paragraph: RichExtensionClass;
  export const Heading: RichExtensionClass;
  export const Blockquote: RichExtensionClass;
  export const BulletList: RichExtensionClass;
  export const OrderedList: RichExtensionClass;
  export const ListItem: RichExtensionClass;
  export const TaskList: RichExtensionClass;
  export const TaskItem: RichExtensionClass;
  export const CodeBlock: RichExtensionClass;
  export const CodeBlockHighlight: RichExtensionClass;
  export const HardBreak: RichExtensionClass;
  export const HorizontalRule: RichExtensionClass;
  export const Bold: RichExtensionClass;
  export const Italic: RichExtensionClass;
  export const Strike: RichExtensionClass;
  export const Code: RichExtensionClass;
  export const Underline: RichExtensionClass;
  export const RichLink: RichExtensionClass;
  export const Highlight: RichExtensionClass;
  export const Subscript: RichExtensionClass;
  export const Superscript: RichExtensionClass;
  export const RichTextStyle: RichExtensionClass;
  export const TextAlign: RichExtensionClass;
  export const History: RichExtensionClass;
  export const TrailingNode: RichExtensionClass;
  export const Typography: RichExtensionClass;
  export const ListKeymap: RichExtensionClass;
  export const TableKit: RichExtensionClass;
  export const RichTable: RichExtensionClass;
  export const RichTableHeader: RichExtensionClass;
  export const RichTableRow: RichExtensionClass;
  export const RichTableCell: RichExtensionClass;
  export interface RichMoveTableOptions {from:number;to:number;select?:boolean;table?:number}
  export function insertTable(options?:{rows?:number;cols?:number;withHeaderRow?:boolean}):RichCommand;
  export function setCellSelection(options:{anchorCell:number;headCell?:number}):RichCommand;
  export function setCellAttribute(name:string,value:unknown):RichCommand;
  export function setColumnWidth(options:{col:number;width?:number|null;table?:number}):RichCommand;
  export function setRowHeight(options:{row:number;height?:number|null;table?:number}):RichCommand;
  export function moveTableRow(options:RichMoveTableOptions):RichCommand;
  export function moveTableColumn(options:RichMoveTableOptions):RichCommand;
  export function addColumnBefore():RichCommand;
  export function addColumnAfter():RichCommand;
  export function deleteColumn():RichCommand;
  export function addRowBefore():RichCommand;
  export function addRowAfter():RichCommand;
  export function deleteRow():RichCommand;
  export function deleteTable():RichCommand;
  export function mergeCells():RichCommand;
  export function splitCell():RichCommand;
  export function mergeOrSplit():RichCommand;
  export function toggleHeaderColumn():RichCommand;
  export function toggleHeaderRow():RichCommand;
  export function toggleHeaderCell():RichCommand;
  export function goToNextCell():RichCommand;
  export function goToPreviousCell():RichCommand;
  export function fixTables():RichCommand;
  export interface RichSuggestionOptions {
    key?:string; char?:string; allowSpaces?:boolean; allowToIncludeChar?:boolean; allowedPrefixes?:string[];
    anyPrefix?:boolean; startOfLine?:boolean; captureKeys?:string[]; decorationClass?:string; decorationEmptyClass?:string;
  }
  export interface RichSuggestionState {
    active:boolean; open:boolean; range:RichRange; query?:string; text?:string; decorationId?:string; lastKey?:string; keyCount:number;
  }
  export function suggestion(options?:RichSuggestionOptions): RichEditorPlugin;
  export function replaceSuggestion(content:RichContent,key?:string): RichCommand;
  export function setSuggestionOpen(open:boolean,key?:string): RichCommand;
  export function exitSuggestion(key?:string): RichCommand;
  export function command(name:string,args?:Record<string,unknown>): RichCommand;
  export interface RichTransaction { meta?:Record<string,unknown>; doc: RichNodeJSON; selection: RichSelection; docChanged: boolean }
  export interface RichChange extends RichTransaction { revision: number; origin: string }
  export interface RichSliceJSON { content?: RichNodeJSON[]; openStart?: number; openEnd?: number }
  /** Serialized transform step. The active editor schema validates its payload at dispatch. */
  export interface RichStepJSON { stepType:string; [key:string]:unknown }
  export interface RichTransactionJSON {
    id?:number;
    time?:number;
    docChanged?:boolean;
    origin?:string;
    storedMarks?:RichNodeJSON["marks"]|null;
    meta?:Record<string,unknown>;
    steps: RichStepJSON[];
    selection?: {type:"text"|"node";anchor:number;head?:number} | {type:"all"};
  }
  export class RichEditorPlugin {
    dispose(): void;
    [Symbol.dispose](): void;
    constructor(key: string);
    readonly key: string;
    handlePaste(fn:(slice:RichSliceJSON,clipboard:{text:string;html:string}) => boolean): this;
    transformPasted(fn:(slice:RichSliceJSON) => RichSliceJSON): this;
    filterTransaction(filter: (tr: RichTransaction) => boolean): this;
    appendTransaction(fn:(transactions:RichTransactionJSON[],state:RichEditorSession["state"]) => RichTransactionJSON|null): this;
    captureKeys(keys:string[],handler:(key:string)=>void): this;
    capturing:boolean;
  }
  export function markdown(options?: {paste?: boolean;copyAsMarkdown?: boolean}): RichEditorPlugin;
  export interface RichLinkOptions {
    autolink?:boolean; linkOnPaste?:boolean; openOnClick?:boolean; enableClickSelection?:boolean;
    protocols?:string[]; defaultProtocol?:string;
  }
  export function link(options?:RichLinkOptions): RichEditorPlugin;
  export function setLink(attrs:Record<string,unknown>): RichCommand;
  export function toggleLink(attrs?:Record<string,unknown>): RichCommand;
  export function unsetLink(): RichCommand;
  export type RichCountMode = "textSize" | "nodeSize";
  export function characterCount(options?:{mode?:RichCountMode;limit?:number;autoTrim?:boolean}): RichEditorPlugin;
  export function setCharacterLimit(limit:number|null): RichCommand;
  export function withMention(schema:RichSchema,options?:{name?:string;char?:string}): RichSchema;
  export function insertMention(range:RichRange,id:string,label?:string,name?:string): RichCommand;
  export function history(options?: {depth?: number;newGroupDelay?:number}): RichEditorPlugin;
  export function keymap(bindings:Record<string,RichCommand>): RichEditorPlugin;
  export function baseKeymap(): RichEditorPlugin;
  export function starterKeymap(): RichEditorPlugin;
  export function starterKit(): RichEditorPlugin;
  export interface RichInputRule {rule:string;pattern:string;name?:string;attrs?:Record<string,unknown>;replacement?:string}
  export function inputRules(rules:RichInputRule[]): RichEditorPlugin;
  export function textRule(pattern:string,replacement:string): RichInputRule;
  export function markRule(pattern:string,name:string,attrs?:Record<string,unknown>): RichInputRule;
  export function wrappingRule(pattern:string,name:string,attrs?:Record<string,unknown>): RichInputRule;
  export function textblockRule(pattern:string,name:string,attrs?:Record<string,unknown>): RichInputRule;
  export function typographyRules(): RichInputRule[];
  export function markdownRules(): RichInputRule[];
  export interface RichRange {from:number;to:number}
  export interface RichSearchQuery {
    search:string; caseSensitive?:boolean; regexp?:boolean; wholeWord?:boolean; literal?:boolean; replace?:string;
  }
  export interface RichSearchOptions {
    initialQuery?:RichSearchQuery; initialRange?:RichRange; matchClass?:string; activeMatchClass?:string;
  }
  export function search(options?:RichSearchOptions): RichEditorPlugin;
  export function setSearchState(query:RichSearchQuery,range?:RichRange): RichCommand;
  export function findNext(): RichCommand;
  export function findNextNoWrap(): RichCommand;
  export function findPrev(): RichCommand;
  export function findPrevNoWrap(): RichCommand;
  export function replaceNext(): RichCommand;
  export function replaceNextNoWrap(): RichCommand;
  export function replaceCurrent(): RichCommand;
  export function replaceAll(): RichCommand;
  export type RichFormat = "markdown" | "text" | "html" | "json";
  export type RichContent = string | RichNodeJSON | RichNodeJSON[];
  export interface RichSchemaSpec {
    topNode?:string;
    nodes: Record<string,NonNullable<RichExtensionConfig["node"]> & {marks?:string}>;
    marks?: Record<string,{inclusive?:boolean;attrs?:Record<string,{default?:unknown}>}>;
  }
  export class RichSchema {
    dispose(): void;
    [Symbol.dispose](): void;
    private constructor();
    readonly topNode:string;
    readonly nodes:string[];
    readonly marks:string[];
    check(doc:RichNodeJSON): RichNodeJSON;
    parse(content:RichContent,format?:RichFormat): RichNodeJSON;
    parseMarkdown(text:string): RichNodeJSON;
    serialize(doc:RichNodeJSON,format?:RichFormat): string;
  }
  export function starterSchema(): RichSchema;
  export function defineSchema(spec:RichSchemaSpec): RichSchema;
  export interface RichEditorOptions {
    schema?: RichSchema | RichSchemaSpec;
    plugins?: RichEditorPlugin[]; extensions?: (RichExtension | RichExtensionClass)[];
    editable?: boolean;
    doc?: RichNodeJSON;
    content?: string | RichNodeJSON | RichNodeJSON[]; format?: "markdown" | "text" | "json" | "html";
  }
  export interface RichCommand { readonly type: string }
  export function chain(commands:RichCommand[]): RichCommand;
  export function first(commands:RichCommand[]): RichCommand;
  export function selectAll(): RichCommand;
  export function wrapIn(name:string,attrs?:Record<string,unknown>): RichCommand;
  export function wrapInList(name:string,attrs?:Record<string,unknown>): RichCommand;
  export function lift(): RichCommand;
  export function liftListItem(name:string): RichCommand;
  export function splitListItem(name:string): RichCommand;
  export function sinkListItem(name:string): RichCommand;
  export function setNodeSelection(pos:number): RichCommand;
  export function setNodeAttribute(pos:number,name:string,value:unknown): RichCommand;
  export function setTextSelection(anchor:number,head?:number): RichCommand;
  export function insertText(text:string): RichCommand;
  export function insertContentAt(position:number|RichRange,content:RichContent,options?:{format?:RichFormat;updateSelection?:boolean}):RichCommand;
  export function insertContent(content:string | RichNodeJSON | RichNodeJSON[],format?:"markdown"|"text"|"json"|"html"): RichCommand;
  export function toggleMark(name:string,attrs?:Record<string,unknown>): RichCommand;
  export function setMark(name:string,attrs?:Record<string,unknown>): RichCommand;
  export function unsetMark(name:string): RichCommand;
  export function focus(position?:"start"|"end"|"all"|number|null): RichCommand;
  export function clearNodes(): RichCommand;
  export function setNode(name:string,attrs?:Record<string,unknown>|null): RichCommand;
  export function toggleWrap(name:string,attrs?:Record<string,unknown>|null): RichCommand;
  export function toggleList(listName:string,itemName:string,keepMarks?:boolean|null,attrs?:Record<string,unknown>|null): RichCommand;
  export function joinItemBackward(): RichCommand;
  export function joinItemForward(): RichCommand;
  export function deleteNode(name:string): RichCommand;
  export function deleteCurrentNode(): RichCommand;
  export function deleteRange(range:RichRange): RichCommand;
  export function cut(range:RichRange,targetPos:number): RichCommand;
  export function scrollIntoView(): RichCommand;
  export function setMeta(key:string,value:unknown): RichCommand;
  export function extendMarkRange(name:string,attrs?:Record<string,unknown>|null): RichCommand;
  export function unsetAllMarks(): RichCommand;
  export function updateAttributes(name:string,attrs:Record<string,unknown>): RichCommand;
  export function resetAttributes(name:string,attrs:string|string[]): RichCommand;
  export function setBlockType(name:string,attrs?:Record<string,unknown>): RichCommand;
  export function toggleNode(name:string,fallback:string,attrs?:Record<string,unknown>): RichCommand;
  export function undo(): RichCommand;
  export function redo(): RichCommand;
  export function createRichEditor(options?:RichEditorOptions): RichEditorSession;
  export interface RichRect {x:number;y:number;width:number;height:number}
  export class RichEditorSession {
    [Symbol.dispose](): void;
    constructor(options?:RichEditorOptions);
    readonly doc: RichNodeJSON;
    getJSON(): RichNodeJSON;
    readonly composing: boolean;
    readonly isEditable: boolean;
    setEditable(editable:boolean): void;
    blur(): void;
    on(event:"focus"|"blur",fn:(event:unknown)=>void): () => void;
    findParentNode(name:string,pos?:number): {pos:number;start:number;depth:number;node:RichNodeJSON} | null;
    dispatch(tr:RichTransactionJSON): void;
    dispatchTransaction: ((tr:RichTransactionJSON)=>void) | null;
    applyTransaction(tr:RichTransactionJSON): void;
    pasteText(text:string): boolean;
    pasteHTML(html:string): boolean;
    getText(): string;
    getHTML(): string;
    getMarkdown(): string;
    suggestion(key?:string): RichSuggestionState | null;
    getAttributes(name:string):Record<string,unknown>;
    getMarkRange(pos:number,name:string,attrs?:Record<string,unknown>):RichRange|null;
    characters(mode?:RichCountMode):number;
    words():number;
    readonly characterLimit:number|null;
    getSearchState(): {query: Required<RichSearchQuery>;range:RichRange|null} | null;
    getMatchHighlights(): RichRange[];
    setContent(content:RichContent,format?:RichFormat): void;
    nodeAt(pos:number): RichNodeJSON | null;
    resolve(pos:number): {pos:number;parent:string;index:number;parentOffset:number;start:number;end:number;depth:number;marks:NonNullable<RichNodeJSON["marks"]>};
    insertContent(content:string | RichNodeJSON | RichNodeJSON[],format?:"markdown"|"text"|"json"|"html"): boolean;
    readonly selection: RichSelection;
    readonly state: {doc:RichNodeJSON;selection:RichSelection};
    readonly revision: number;
    readonly undoDepth: number;
    readonly redoDepth: number;
    readonly isEmpty: boolean;
    run(command: RichCommand): boolean;
    can(command: RichCommand): boolean;
    isActive(name?:string|null,attrs?:Record<string,unknown>|null): boolean;
    posAtCoords(point:{x:number;y:number}): number | null;
    posAtPageCoords(point:{x:number;y:number}): number | null;
    coordsAtPos(pos:number): RichRect | null;
    pageCoordsAtPos(pos:number): RichRect | null;
    nodeRect(pos:number): RichRect | null;
    pageNodeRect(pos:number): RichRect | null;
    selectionRect(): RichRect | null;
    dragBlock(pos:number,page:{x:number;y:number}): void;
    dragTo(page:{x:number;y:number}): void;
    endDrag(): void;
    textBetween(from?:number,to?:number,separator?:string): string;
    on(event:"transaction",fn:(event:Omit<RichChange,"meta"> & {meta:string[]}) => void): () => void;
    on(event:"change"|"selectionChange"|"revision",fn:(event:RichChange) => void): () => void;
    setDecorations(key:string,decorations:{from:number;to:number;kind:"inline";attrs:{class?:string}}[]): void;
    focus(): void;
    dispose(): void;
  }

  export type RichEditorSelection = Pick<RichSelection,"kind"|"anchor"|"head"|"from"|"to"|"empty">;
  export interface RichEditorRef extends NodeRef {
    blur(): void;
    docJson(): Promise<unknown>;
    stateJson(): Promise<unknown>;
    selection(): Promise<RichEditorSelection>;
    setDocJson(doc:unknown): Promise<void>;
    insertText(text:string): void;
    scrollOffset(): Promise<{x:number;y:number}>;
    focus(): void;
    setSelection(anchor:number,head:number): void;
    setScrollOffset(offset:{x:number;y:number}): void;
    scrollToPosition(pos:number,options?:{block?:"start"|"center"|"nearest";animated?:boolean}): void;
  }
  export interface RichEditorStyles {
    selectionHandle?: import("nsh").StyleProp<import("nsh").TextStyle>;
    selectionHandleStart?: import("nsh").StyleProp<import("nsh").TextStyle>;
    selectionHandleEnd?: import("nsh").StyleProp<import("nsh").TextStyle>;
    selectedCell?:Style;
    tableGrip?:Style;
    tableDropIndicator?:Style;
    content?: import("nsh").TextStyle;
    selection?: Style;
    caret?: Style;
    bulletMarker?: import("nsh").TextStyle;
    orderedMarker?: import("nsh").TextStyle;
    taskCheckbox?: Style;
    taskCheckmark?: import("nsh").TextStyle;
    nodes?: Record<string,import("nsh").TextStyle & {borderLeftColor?:Style["color"];borderLeftWidth?:number}>;
    marks?: Record<string,import("nsh").TextStyle>;
  }
  export interface RichEditorTableMenu {
    table:number; row?:number|null; column?:number|null;
    bounds:import("nsh").Measurement["bounds"];
  }
  export interface RichEditorFile { name:string; mime:string; data:Uint8Array }
  export interface RichEditorUnreadFile { name:string; mime:string; size:number }
  export interface RichEditorPastedFiles {
    files:RichEditorFile[];
    tooLarge:RichEditorUnreadFile[];
    uris:string[];
    text:string;
    html:string;
  }
  export interface RichEditorProps extends Omit<ViewProps,"ref"|"children"|"onSelectionChange">, RichEditorOptions {
    ref?: import("nsh").Ref<RichEditorRef>;
    editor?: RichEditorSession;
    editable?: boolean;
    autoFocus?: boolean;
    inputAccessoryViewID?:string;
    autoCorrect?:boolean;
    autoCapitalize?:"none"|"sentences"|"words"|"characters";
    styles?: RichEditorStyles;
    classes?: {selectionHandle?:string|null;selectionHandleStart?:string|null;selectionHandleEnd?:string|null;
      taskCheckbox?:string;taskCheckmark?:string;selectedCell?:string;tableGrip?:string;
      tableResizeHandle?:string;tableDropIndicator?:string;nodes?:Record<string,string>};
    onTableScroll?:()=>void;
    onTableMenu?:(event:RichEditorTableMenu)=>void;
    scrollMargin?: {top?:number;bottom?:number};
    contentLayer?: JSX.Element | null;
    bubbleMenu?: JSX.Element | null;
    bubbleMenuPlacement?:"top"|"bottom"|"left"|"right";
    bubbleMenuOffset?:number;
    onFocus?: () => void;
    onBlur?: () => void;
    onChange?: (event:{change:RichChange}) => void;
    onCompositionChange?: (event:{composing:boolean}) => void;
    onReadonlyInput?: () => void;
    onContentSizeChange?: (event:{contentSize:{width:number;height:number}}) => void;
    onSelectionChange?: (event:{selection:RichEditorSelection}) => void;
    pasteMaxSize?: number;
    onPasteFiles?: (event:{paste:RichEditorPastedFiles}) => void;
    onScroll?: (event:import("nsh").ScrollEvent) => void;
  }
  export function RichEditor(props:RichEditorProps): JSX.Element;
  export const RichImage: RichExtensionClass & {
    configure(options?:Record<string,unknown>): RichExtension;
    extend(spec:{addNodeView:() => (props:{node:RichNodeJSON & {attrs:{src:string;alt?:string;title?:string}}}) => JSX.Element}): RichExtension;
  };

  export interface EditorSelection { anchor: EditorPosition; head: EditorPosition }
  export interface EditorFoldRange { startLine: number; endLine: number }
  export interface EditorEdit { range: EditorRange; text: string }
  export type EditorDiagnosticSeverity = "error" | "warning" | "info" | "hint";
  export type EditorDiagnosticTag = "unnecessary" | "deprecated";
  export interface EditorDiagnosticCodeDescription { href: string }
  export interface EditorLocation { uri: string; range: EditorRange }
  export interface EditorDiagnosticRelatedInformation { location: EditorLocation; message: string }
  export interface EditorDiagnostic {
    range: EditorRange; message: string; severity?: EditorDiagnosticSeverity; source?: string;
    code?: string; codeDescription?: EditorDiagnosticCodeDescription; tags?: EditorDiagnosticTag[];
    relatedInformation?: EditorDiagnosticRelatedInformation[];
  }
  export type EditorToken = "comment" | "keyword" | "string" | "number" | "title" | "attr" | "built" | "deletion";
  export type EditorGutterPlacement = "lines" | "before";
  export type EditorOverviewRulerLane = "left" | "center" | "right" | "full";
  export interface EditorGutterMark {
    placement?: EditorGutterPlacement; class?:string; style?:import("nsh").Style;
  }
  export interface EditorOverviewRulerMark {
    lane?: EditorOverviewRulerLane; class?:string; style?:import("nsh").Style;
  }
  export interface EditorDecoration {
    gutter?: EditorGutterMark; overviewRuler?: EditorOverviewRulerMark;
    token?: EditorToken;
    range: EditorRange; class?: string; style?: import("nsh").TextStyle; fontFamily?: string; fontSize?: number;
    label?: string; labelClass?: string; labelStyle?: import("nsh").Style;
  }
  export type EditorCompletionKind = "text" | "method" | "function" | "constructor" | "field" | "variable" |
    "class" | "interface" | "module" | "property" | "unit" | "value" | "enum" | "keyword" | "snippet" |
    "color" | "file" | "reference" | "folder" | "enumMember" | "constant" | "struct" | "event" | "operator" | "typeParameter";
  export interface EditorCompletionItem {
    label: string; kind?: EditorCompletionKind; detail?: string; documentation?: string;
    insertText?: string; filterText?: string; sortText?: string; range?: EditorRange;
  }
  export interface EditorInlineCompletionRequest { id: number; offset: number; position: EditorPosition }
  export type EditorCompletionTrigger = "typing" | "character" | "invoked";
  export interface EditorCompletionRequest extends EditorInlineCompletionRequest {
    query: string; queryStart: number; trigger: EditorCompletionTrigger; character?: string;
  }
  export interface EditorCompletionAcceptEvent { item: EditorCompletionItem }
  export interface EditorSearch {
    query: string; caseSensitive?: boolean; wholeWord?: boolean; regex?: boolean; inSelection?: boolean;
  }
  export interface EditorSearchResult { count: number; current: number | null; error?: string }
  export type EditorCommand = "indent" | "outdent" | "newline" | "newlineAbove" | "newlineBelow" |
    "goToDefinition" | "showCodeActions" |
    "fold" | "unfold" | "foldAll" | "unfoldAll" | "foldSelection" | "foldRecursive" | "unfoldRecursive" |
    "copy" | "cut" | "paste" | "findNext" | "findPrevious" | "selectAll" | "undo" | "redo" | "findWithSelection" |
    "showCompletions" | "transformToUppercase" | "transformToLowercase";
  export type EditorDefinitionTrigger = "hover" | "press" | "key";
  export interface EditorDefinitionRequest {
    id: number; trigger: EditorDefinitionTrigger; position: EditorPosition; offset: number; range: EditorRange;
  }
  export interface EditorCodeActionRequest { range: EditorRange; position: EditorPosition; bounds?: EditorBounds | null }
  export interface EditorHoverEvent {
    position: EditorPosition; offset: number; range: EditorRange;
    pagePosition: {x:number;y:number}; pageBounds: EditorBounds["pageBounds"];
    modifiers: import("nsh").Modifiers; diagnostics: EditorDiagnostic[];
  }
  export interface EditorTextPressEvent extends Omit<EditorHoverEvent,"pageBounds" | "diagnostics"> { clicks: number }
  export interface EditorBounds {
    bounds: import("nsh").Measurement["bounds"];
    pageBounds: import("nsh").Measurement["bounds"];
  }
  export type EditorScrollEvent = import("nsh").ScrollEvent;
  export interface EditorRef extends NodeRef {
    blur(): void;
    presentDefinitionLink(id: number, range: EditorRange): void;
    hideDefinitionLink(): void;
    fold(line: number): void;
    unfold(line: number): void;
    foldRecursive(line: number): void;
    unfoldRecursive(line: number): void;
    foldLevel(level: number): void;
    foldRange(range: EditorFoldRange): void;
    folds(): Promise<EditorFoldRange[]>;
    setFolds(ranges: EditorFoldRange[]): void;
    showCompletions(): void;
    presentCompletions(id: number, items: EditorCompletionItem[], incomplete?: boolean): void;
    hideCompletions(): void;
    presentInlineCompletion(id: number, text: string): void;
    hideInlineCompletion(): void;
    setScrollOffset(offset: {x:number;y:number}): void;
    scrollOffset(): Promise<{x:number;y:number}>;
    scrollToLine(line: number): void;
    goToLine(line: number): void;
    revealPosition(position: EditorPosition, center: boolean): void;
    visibleRange(): Promise<EditorRange>;
    caretBounds(): Promise<EditorBounds | null>;
    rangeBounds(range: EditorRange): Promise<EditorBounds[]>;
    value(): Promise<string>;
    setValue(value: string): void;
    edit(edits: EditorEdit[]): void;
    replace(text: string): void;
    replaceAll(text: string): Promise<{count:number}>;
    insert(text: string): void;
    selections(): Promise<EditorSelection[]>;
    setSelections(selections: EditorSelection[]): void;
    selectedText(): Promise<string>;
    offsetToPosition(offset: number): Promise<EditorPosition>;
    positionToOffset(position: EditorPosition): Promise<number>;
    canUndo(): Promise<boolean>;
    canRedo(): Promise<boolean>;
    run(command: EditorCommand): void;
    focus(): void;
  }
  export type EditorStyles = Partial<Record<"content" | "unnecessaryText" | "deprecatedText" | "gutter" |
    "overviewRuler" | "whitespace" | "caret" | "definitionLink" | "foldMarker" | "foldPlaceholder" | "lineNumber" | "activeLineNumber" | "activeLine" | "indentGuide", import("nsh").TextStyle>>;
  export type EditorClasses = Partial<Record<keyof EditorStyles,string>>;
  export type EditorBlockPlacement = "above" | "below";
  export interface EditorBlock {
    id:string; line:number; height:number; placement?:EditorBlockPlacement;
  }
  export interface EditorContextMenuEvent {
    position:EditorPosition; x:number; y:number;
    selection?:{x:number;y:number;width:number;height:number};
  }
  export interface EditorProps extends Omit<ViewProps, "children" | "ref"|"onSelectionChange"|"onContextMenu"> {
    onContextMenu?: (event:EditorContextMenuEvent)=>void;
    /** NSH contextually types the mount callback with EditorRef. At teardown this runtime
     * also calls it with null. Guard the argument before dereferencing it. */
    ref?: EditorRef | import("nsh").Signal<EditorRef | null> | import("nsh").Signal<EditorRef | undefined> |
      (((ref: EditorRef) => void) & { readonly set?: never });
    value?: string;
    defaultValue?: string;
    placeholder?: string;
    autoFocus?: boolean;
    readOnly?: boolean;
    softWrap?: boolean;
    fontFamily?: string;
    fontSize?: number;
    lineHeight?: number;
    blocks?: readonly EditorBlock[];
    renderBlock?: (block:EditorBlock) => JSX.Element;
    onDefinitionRequest?: (event: EditorDefinitionRequest) => void;
    onCodeActionRequest?: (event: EditorCodeActionRequest) => void;
    onHover?: (event: EditorHoverEvent) => void;
    onHoverEnd?: () => void;
    onTextPress?: (event: EditorTextPressEvent) => void;
    onScroll?: (event: EditorScrollEvent) => void;
    minRows?: number;
    maxRows?: number;
    onChange?: (e: {value: string}) => void;
    onSelectionChange?: (e: {selections: EditorSelection[]}) => void;
    language?: string | null;
    highlighting?: boolean;
    lineNumbers?: boolean;
    onLineNumberPress?: (event: {line: number}) => void;
    tabSize?: number | null;
    hardTabs?: boolean | null;
    autoIndent?: boolean;
    folding?: boolean;
    foldRanges?: EditorFoldRange[] | null;
    onFoldChange?: (event: {folds: EditorFoldRange[]}) => void;
    gutterDecorationsWidth?: number;
    scrollbarInset?: Partial<Record<"top"|"right"|"bottom"|"left",number>>;
    showWhitespaces?: boolean;
    indentGuides?: boolean;
    activeLine?: boolean;
    autoClose?: boolean;
    scrollBeyondLastLine?: boolean | number;
    cursorSurroundingLines?: number | null;
    decorations?: EditorDecoration[];
    diagnostics?: EditorDiagnostic[];
    styles?: EditorStyles;
    classes?: EditorClasses;
    completion?: boolean;
    completionTriggerCharacters?: string[];
    inlineCompletionDelay?: number;
    onCompletionRequest?: (e: EditorCompletionRequest) => void;
    onCompletionAccept?: (e: EditorCompletionAcceptEvent) => void;
    onInlineCompletionRequest?: (e: EditorInlineCompletionRequest) => void;
    search?: EditorSearch | null;
    onSearchChange?: (e: {result: EditorSearchResult}) => void;
    onFindWithSelection?: (e: {query: string}) => void;
    onFocus?: () => void;
    onBlur?: () => void;
  }
  export function Editor(props: EditorProps): JSX.Element;

  export interface TextViewDocument { blocks: TextViewBlock[]; footnotes?: TextViewFootnote[] }
  export interface TextViewFootnote { label: string; index: number; children: TextViewBlock[] }
  export type TextViewAlert = "note" | "tip" | "important" | "warning" | "caution";
  export interface TextViewListItem { checked?: boolean; children: TextViewBlock[] }
  export interface TextViewCodeBlock {
    id?: string; language?: string; meta?: string; code: string; content?: TextViewInline[]; wrap?: boolean;
  }
  export interface TextViewTable {
    align?: ("left" | "right" | "center" | "none")[];
    head: {content: TextViewInline[]; colspan?: number}[];
    rows?: {content: TextViewInline[]; colspan?: number}[][];
  }
  export interface TextViewImage {
    src: string; alt?: string; title?: string;
    width?: number | `${number}%`; height?: number | `${number}%`;
  }
  export interface TextViewImageLink { url:string; title?:string }
  export interface TextViewImageContext { link?:TextViewImageLink }
  export interface TextViewMath { tex:string; display:boolean }
  export interface TextViewCustomNode {
    name: string; text?: string; attributes?: Record<string,string>; data?: unknown;
    children?: TextViewBlock[]; content?: TextViewInline[];
  }
  export type TextViewBlock =
    | {type: "paragraph"; content: TextViewInline[]; align?: "left" | "center" | "right"}
    | {type: "heading"; level: 1|2|3|4|5|6; content: TextViewInline[]; anchor?: string; align?: "left" | "center" | "right"}
    | {type: "blockquote"; alert?: TextViewAlert; children: TextViewBlock[]}
    | {type: "list"; ordered?: boolean; start?: number; loose?: boolean; items: TextViewListItem[]}
    | ({type: "codeBlock"} & TextViewCodeBlock)
    | {type: "math"; tex: string}
    | ({type: "table"} & TextViewTable)
    | {type: "rule"}
    | {type: "details"; open?: boolean; summary: TextViewInline[]; children: TextViewBlock[]}
    | ({type: "custom"} & TextViewCustomNode);
  export type TextViewInline =
    | {type: "text" | "keyboard"; text: string}
    | {type: "strong" | "emphasis" | "strikethrough" | "underline" | "superscript" | "subscript" | "small"; content: TextViewInline[]}
    | {type: "highlight" | "textStyle"; color?: string; content: TextViewInline[]}
    | {type: "code"; code: string}
    | {type: "link"; url: string; title?: string; content: TextViewInline[]}
    | ({type: "image"} & TextViewImage)
    | {type: "math"; tex: string}
    | {type: "break"}
    | {type: "footnoteReference"; label: string; index: number}
    | ({type: "custom"} & TextViewCustomNode);
  export interface MarkdownExtension { name:string; pattern?:string; language?:string; tag?:string; container?:string }
  export interface MarkdownOptions {
    math?: boolean; html?: boolean; alerts?: boolean; links?: boolean; images?: boolean;
    frontmatter?: boolean; preserveLineBreaks?: boolean; streaming?: boolean;
  }
  export interface TextViewStyle extends Omit<Style,"fontWeight"> {
    fontWeight?: Style["fontWeight"] | number;
    fontFamily?: string;
    lineHeight?: number;
    letterSpacing?: number;
    textDecorationLine?: "none" | "underline" | "line-through";
    borderTopColor?: Style["color"];
  }
  export interface TextViewMenuItem { id:string; label?:string }
  export interface TextViewContextMenuSelectEvent { id:string; url?:string }
  export interface TextViewCodeAction { id: string; label?: string }
  export interface TextViewCodeActionEvent { id: string; code: TextViewCodeBlock }
  export interface TextViewTaskPressEvent { index:number; checked:boolean }
  export interface TextViewLinkPressEvent { url: string; modifiers: import("nsh").Modifiers }
  export type TextViewStyles = Partial<Record<TextViewBlock["type"] | TextViewInline["type"] |
    "root" | "heading1" | "heading2" | "heading3" | "heading4" | "heading5" | "heading6" |
    "alert" | "codeBlockCode" | "codeBlockHeader" | "codeBlockScroll" | "tableGrid" | "tableScroll" | "mathBlock" | "listItem" | "listItemContent" | "listMarker" | "taskMarker" | "taskMarkerChecked" |
    "tableRow" | "tableHead" | "tableCell" | "tableHeaderCell" | "searchMatch" | "currentSearchMatch", TextViewStyle>>;
  /** Half-open offsets in the UTF-16 string returned by TextView.plainText. */
  export interface TextViewRange { start: number; end: number }
  export type TextSelectionFormat = "plain" | "markdown" | "html";
  export interface TextSelectionOptions { format?: TextSelectionFormat }
  export type TextViewSelectionEvent = Omit<import("nsh").TextSelectionEvent,"anchor"|"focus">;
  export interface TextViewRef extends NodeRef {
    selectedText(options?: TextSelectionOptions): Promise<string>;
    revealRange(range: TextViewRange): void;
  }
  export interface TextViewProps extends Omit<ViewProps, "children" | "ref" | "onSelectionChange"> {
    onSelectionChange?: (event:TextViewSelectionEvent) => void;
    ref?: import("nsh").Ref<TextViewRef>;
    searchMatches?: readonly TextViewRange[];
    currentSearchMatch?: number;
    document?: TextViewDocument;
    markdown?: string;
    html?: string;
    options?: MarkdownOptions;
    extensions?: readonly MarkdownExtension[];
    styles?: TextViewStyles;
    selectable?: boolean;
    links?: "open" | "report";
    onLinkPress?: (event: TextViewLinkPressEvent) => void;
    onTaskPress?: (event: TextViewTaskPressEvent) => void;
    onImagePress?: (event: {image:TextViewImage}) => void;
    renderImage?: (image: TextViewImage, context:TextViewImageContext) => JSX.Element;
    renderMath?: (math: TextViewMath) => JSX.Element;
    renderCustom?: (node: TextViewCustomNode) => JSX.Element;
    contextMenu?: readonly TextViewMenuItem[];
    onContextMenuSelect?: (event:TextViewContextMenuSelectEvent)=>void;
    codeBlockScrollbar?: boolean;
    tableScrollbar?: boolean;
    renderCodeBlock?: (code: TextViewCodeBlock) => JSX.Element;
    renderCodeBlockAction?: (action: TextViewCodeAction) => JSX.Element;
    renderTableActions?: (table: TextViewTable) => JSX.Element;
    codeBlockActions?: readonly TextViewCodeAction[];
    onCodeBlockAction?: (event: TextViewCodeActionEvent) => void;
    streamingCaret?: JSX.Element;
    classes?: Partial<Record<keyof TextViewStyles,string>>;
  }
  export function TextView(props: TextViewProps): JSX.Element;
  export namespace TextView {
    function parse(source: string, options?: MarkdownOptions, extensions?: readonly MarkdownExtension[]): TextViewDocument;
    function parseHtml(source: string, extensions?: readonly MarkdownExtension[]): TextViewDocument;
    function plainText(document: TextViewDocument): string;
  }

  export interface InputProps extends Omit<import("nsh").InputProps, "onChange" | "onInputChange" | "ref"> {
    ref?: import("nsh").InputRef | import("nsh").Signal<import("nsh").InputRef | null> | import("nsh").Signal<import("nsh").InputRef | undefined> |
      (((input: import("nsh").InputRef) => void) & { readonly set?: never });
    defaultValue?: string;
    autoFocus?: boolean;
    submitBehavior?: "submit" | "blurAndSubmit" | "newline";
    onChange?: (event: { value: string }) => void;
    onSubmit?: (event: { text: string }) => void;
    onFocus?: () => void;
    onBlur?: () => void;
  }
  export function Input(props: InputProps): JSX.Element;
  interface ControlProps extends Omit<ViewProps, "children" | "checkedStyle" | "selectedStyle"> {
    checkedStyle?: Style;
    selectedStyle?: Style;
    children?: JSX.Element | string | readonly (JSX.Element | string)[];
  }
  export interface CollapsibleProps extends ControlProps {
    open?:boolean; reveal?:boolean; revealSpring?:import("nsh").MotionSpring; content?:JSX.Element;
  }
  export function Collapsible(props:CollapsibleProps): JSX.Element;
  export interface AccordionProps extends Omit<ControlProps, "onChange"> {
    value?:readonly string[]; multiple?:boolean; onChange?:(event:{value:string[]})=>void;
  }
  export interface AccordionItemProps extends ControlProps { value:string }
  export interface AccordionHeaderProps extends ControlProps { level?:number }
  export interface AccordionTriggerProps extends ControlProps {}
  export interface AccordionPanelProps extends ControlProps {
    reveal?:boolean; revealSpring?:import("nsh").MotionSpring; keepMounted?:boolean;
  }
  export function Accordion(props:AccordionProps): JSX.Element;
  export function AccordionItem(props:AccordionItemProps): JSX.Element;
  export function AccordionHeader(props:AccordionHeaderProps): JSX.Element;
  export function AccordionTrigger(props:AccordionTriggerProps): JSX.Element;
  export function AccordionPanel(props:AccordionPanelProps): JSX.Element;
  export type CalendarValue = string | [string | null, string | null] | null;
  export type DateMatcher = readonly number[] | {before?:string|null; after?:string|null} |
    {from?:string|null; to?:string|null} | ((date:string)=>boolean);
  export type CalendarItemKind = "previous" | "monthToggle" | "yearToggle" | "next" | "weekday" | "day" | "month" | "year";
  export interface CalendarEntry {
    kind:CalendarItemKind; value:number; date?:string; year:number; month:number; today:boolean; outside:boolean;
  }
  export interface CalendarProps extends Omit<ControlProps, "onChange" | "children"> {
    value?:CalendarValue; defaultValue?:CalendarValue; defaultMonth?:string; range?:boolean;
    numberOfMonths?:number; firstDayOfWeek?:number; yearRange?:readonly [number,number];
    disabledMatcher?:DateMatcher; previousAccessibilityLabel?:string; nextAccessibilityLabel?:string;
    headerClass?:string; headerStyle?:Style; bodyClass?:string; bodyStyle?:Style;
    monthClass?:string; monthStyle?:Style; rowClass?:string; rowStyle?:Style;
    itemClass?:string; itemStyle?:Style; renderItem?:(entry:CalendarEntry)=>JSX.Element;
    onChange?:(event:{value:CalendarValue})=>void;
    onChangeStart?:(event:{value:CalendarValue})=>void;
  }
  export function Calendar(props: CalendarProps): JSX.Element;
  export type DatePickerValue = CalendarValue;
  export interface DateRangePreset { label:string; value:DatePickerValue; description?:string }
  export interface DatePickerProps extends CalendarProps,
      Omit<PopoverProps, "children" | "testID" | "anchor"> {
    dateFormat?:string; timePrecision?:TimePrecision; hourCycle?:HourCycle;
    defaultTime?:string; cleanable?:boolean; presets?:readonly DateRangePreset[];
    header?:JSX.Element; footer?:JSX.Element;
    backdropClass?:string; backdropStyle?:Style; contentClass?:string; contentStyle?:Style;
    presetsClass?:string; presetsStyle?:Style; presetClass?:string; presetStyle?:Style;
    presetDescriptionClass?:string; presetDescriptionStyle?:Style;
    calendarClass?:string; calendarStyle?:Style; timeClass?:string; timeStyle?:Style;
    timeLabel?:JSX.Element; timeFieldClass?:string; timeFieldStyle?:Style; timeAccessibilityLabel?:string;
    segmentClass?:string; segmentStyle?:Style; separatorClass?:string; separatorStyle?:Style;
    renderSegment?:(entry:TimeFieldSegmentEntry)=>JSX.Element;
    clearButtonClass?:string; clearButtonStyle?:Style; clearButton?:JSX.Element;
    clearButtonAccessibilityLabel?:string;
  }
  export function DatePicker(props: DatePickerProps): JSX.Element;
  export type TimePrecision = "minute" | "second";
  export type HourCycle = "h12" | "h23";
  export type TimeSegment = "hour" | "minute" | "second" | "period";
  export type PaginationItemKind = "previous" | "next" | "page" | "ellipsis";
  export interface PaginationItemState {
    kind:PaginationItemKind; page:number; start?:number; end?:number; current:boolean; disabled:boolean;
  }
  export interface PaginationProps extends Omit<ControlProps,"onChange"> {
    page:number; totalPages:number; visiblePages?:number; compact?:boolean;
    previousAccessibilityLabel?:string; nextAccessibilityLabel?:string;
    itemClass?:string; itemStyle?:import("nsh").StyleProp;
    renderItem?:(item:PaginationItemState)=>JSX.Element;
    onChange?:(event:{page:number})=>void;
  }
  export function Pagination(props:PaginationProps): JSX.Element;
  export interface NumberInputRef extends NodeRef { focus():void }
  export interface NumberInputProps extends Omit<ControlProps,"ref"|"children"|"onChange"|"onSubmit"> {
    value?:number|null; defaultValue?:number|null; min?:number; max?:number; step?:number;
    readonly?:boolean; placeholder?:string; controlsRight?:boolean;
    prefix?:JSX.Element; suffix?:JSX.Element;
    incrementButton?:JSX.Element; decrementButton?:JSX.Element;
    inputClass?:string; inputStyle?:import("nsh").StyleProp;
    incrementButtonClass?:string; incrementButtonStyle?:import("nsh").StyleProp;
    decrementButtonClass?:string; decrementButtonStyle?:import("nsh").StyleProp;
    controlsClass?:string; controlsStyle?:import("nsh").StyleProp;
    onChange?:(event:{value:number|null})=>void;
    onSubmit?:(event:{value:number|null})=>void;
    ref?:import("nsh").Ref<NumberInputRef>;
  }
  export function NumberInput(props:NumberInputProps): JSX.Element;
  export type OtpInputValidationType = "numeric" | "alphanumeric";
  export interface OtpInputCompleteEvent { value:string }
  export interface OtpInputRef extends NodeRef { focus():void }
  export interface OtpInputProps extends Omit<ControlProps,"ref"|"children"|"onChange"> {
    length:number; validationType?:OtpInputValidationType; groups?:number;
    value?:string; defaultValue?:string; masked?:boolean;
    cellClass?:string; cellStyle?:import("nsh").StyleProp;
    groupClass?:string; groupStyle?:import("nsh").StyleProp;
    caretClass?:string; caretStyle?:import("nsh").StyleProp;
    onChange?:(event:{value:string})=>void;
    onComplete?:(event:OtpInputCompleteEvent)=>void;
    ref?:import("nsh").Ref<OtpInputRef>;
  }
  export function OtpInput(props:OtpInputProps): JSX.Element;
  export interface TimeFieldSegmentEntry { segment:TimeSegment; value:number; label:string }
  export interface TimeFieldProps extends Omit<ControlProps, "children" | "onChange"> {
    value?:string; defaultValue?:string; min?:string; max?:string;
    precision?:TimePrecision; hourCycle?:HourCycle;
    segmentClass?:string; segmentStyle?:Style; separatorClass?:string; separatorStyle?:Style;
    renderSegment?:(entry:TimeFieldSegmentEntry)=>JSX.Element;
    onChange?:(event:{value:string})=>void;
  }
  export function TimeField(props: TimeFieldProps): JSX.Element;
  export interface TablePartProps extends ControlProps {}
  export interface TableProps extends TablePartProps {}
  export function Table(props: TableProps): JSX.Element;
  export function TableHeader(props: TablePartProps): JSX.Element;
  export function TableBody(props: TablePartProps): JSX.Element;
  export function TableFooter(props: TablePartProps): JSX.Element;
  export function TableRow(props: TablePartProps): JSX.Element;
  export function TableHead(props: TablePartProps): JSX.Element;
  export function TableCell(props: TablePartProps): JSX.Element;
  export function TableCaption(props: TablePartProps): JSX.Element;
  export type DataTableAlign = "start" | "center" | "end";
  export type ColumnFixed = boolean | "left" | "right" | "none";
  export type DataTableSortDirection = "ascending" | "descending";
  export interface DataTableColumn {
    key:string; title?:string; width?:number; minWidth?:number; maxWidth?:number;
    fitPadding?:number; autoFit?:boolean; grow?:number; align?:DataTableAlign;
    fixed?:ColumnFixed; sortable?:boolean; movable?:boolean; resizable?:boolean;
    selectable?:boolean; hidden?:boolean; cellClass?:string; headerClass?:string;
    positiveClass?:string; negativeClass?:string;
  }
  export interface DataTableColumnGroup { label:string; span:number }
  export interface DataTableSort { key:string; direction:DataTableSortDirection }
  export interface DataTableCellPosition { row:number; column:number }
  export interface DataTableCellRange { start:DataTableCellPosition; end:DataTableCellPosition }
  export interface DataTableRange { start:number; end:number }
  export interface DataTableTarget { row?:number|null; column?:number|null }
  export interface DataTableSelection extends DataTableTarget { range?:DataTableCellRange }
  export interface DataTableContextMenu extends DataTableTarget { x:number; y:number }
  export interface DataTableColumnMove { key:string; from:number; to:number; order:string[] }
  export interface DataTableCellClass extends DataTableCellPosition { class:string }
  export interface DataTableCell extends DataTableCellPosition { key:string; text:string; selected:boolean }
  export interface DataTableHeaderCell { column:number; key:string; title:string; sort?:DataTableSortDirection|null; selected:boolean }
  export interface DataTableColumnPress { column:number; clicks:number; shift:boolean; control:boolean; alt:boolean; platform:boolean }
  export interface DataTablePress extends Omit<DataTableColumnPress,"column"> { row:number; column?:number }
  export interface DataTableDump { headers:string[]; rows:string[][] }
  export interface DataTableRef extends NodeRef {
    scrollToRow(row:number, animated?:boolean):void;
    scrollToColumn(key:string, animated?:boolean):void;
    selection():Promise<DataTableSelection|null>;
    select(selection?:DataTableSelection|null):void;
    visibleRows():Promise<DataTableRange>;
    visibleColumns():Promise<DataTableRange>;
    columnWidths():Promise<number[]>;
    setColumnWidth(key:string,width:number):void;
    fitColumn(key:string):Promise<number>;
    dump(start?:number,end?:number):Promise<DataTableDump>;
    copy():void; focus():void; blur():void;
    menuTarget():Promise<DataTableTarget|null>; clearMenuTarget():void;
  }
  export type DataTablePart = "root"|"header"|"groupCell"|"headerCell"|"headerContent"|"headerCellDragging"|
    "headerCellSorted"|"headerCellSelected"|"sortIndicator"|"sortAscending"|"sortDescending"|"resizeHandle"|
    "moveIndicator"|"row"|"rowOdd"|"rowHover"|"rowSelected"|"rowActive"|"cell"|"cellSelected"|"cellActive"|
    "cellColumnSelected"|"rowHeader"|"rowHeaderHighlighted"|"rowHeaderCorner"|"fixedEdge"|"selectionFill"|"selectionOutline"|"empty";
  export type DataTableClasses = Partial<Record<DataTablePart,string>>;
  export type DataTableStyles = Partial<Record<DataTablePart,Style>>;
  export type DataTableRows = readonly (object|readonly unknown[])[];
  export interface DataTableProps extends Omit<ControlProps,"ref"|"children"|"onContextMenu"|"onSelectionChange"> {
    ref?:import("nsh").Ref<DataTableRef>; columns?:readonly DataTableColumn[]; data?:DataTableRows;
    rowCount?:number; dataStart?:number; rowHeight?:number; headerHeight?:number;
    groups?:readonly (readonly DataTableColumnGroup[])[]; sort?:DataTableSort|null;
    rowSelectable?:boolean; columnSelectable?:boolean; cellSelectable?:boolean; cellRangeSelectable?:boolean;
    selectOnModifierPress?:boolean; selection?:DataTableSelection|null; loopSelection?:boolean; rowHeader?:boolean;
    stripe?:boolean; resizableColumns?:boolean; movableColumns?:boolean;
    loading?:boolean; hasMore?:boolean; loadMoreThreshold?:number;
    fontSize?:number; fontFamily?:string; scrollbar?:boolean; verticalScrollbar?:boolean; horizontalScrollbar?:boolean; bounces?:boolean;
    rowClasses?:readonly string[]; cellClasses?:readonly DataTableCellClass[]; classes?:DataTableClasses; styles?:DataTableStyles;
    renderCell?:(cell:DataTableCell)=>JSX.Element;
    renderHeaderCell?:(cell:DataTableHeaderCell)=>JSX.Element;
    empty?:JSX.Element|(()=>JSX.Element); loadingView?:JSX.Element|(()=>JSX.Element);
    onSelectionChange?:(event:{selection:DataTableSelection|null})=>void;
    onSortChange?:(event:{sort:DataTableSort|null})=>void;
    onColumnPress?:(event:DataTableColumnPress)=>void;
    onRowPress?:(event:DataTablePress)=>void;
    onDoublePress?:(event:{target:DataTableTarget})=>void;
    onRowActivate?:(event:{row:number})=>void;
    onContextMenu?:(event:DataTableContextMenu)=>void;
    onColumnResize?:(event:{key:string;width:number})=>void;
    onColumnMove?:(event:DataTableColumnMove)=>void;
    onVisibleRowsChange?:(event:{range:DataTableRange})=>void;
    onVisibleColumnsChange?:(event:{range:DataTableRange})=>void;
    onLoadMore?:()=>void;
  }
  export function DataTable(props: DataTableProps): JSX.Element;
  export type DockSide = "left" | "right" | "top" | "bottom";
  export type DockNode =
    | {type:"tabs"; id?:number; panels:string[]; activeIndex?:number}
    | {type:"split"; id?:number; axis:"horizontal"|"vertical"; children:DockNode[]; sizes?:(number|null)[]};
  export type DockPlacement = "center" | "left" | "right" | "bottom";
  export interface DockRegion { layout:DockNode; size?:number; open?:boolean; collapsible?:boolean }
  export interface DockAreaLayout { center:DockNode; left?:DockRegion; right?:DockRegion; bottom?:DockRegion }
  export interface DockTab { panel:string; active:boolean; index:number; group:number; closable:boolean; zoomed:boolean }
  export interface DockTarget {
    group:number;
    side?:DockSide | null;
    index?:number | null;
    activate?:boolean | null;
    size?:number | null;
  }
  export interface DockAreaRef extends NodeRef {
    groupOf(key:string):Promise<number|null>;
    layout():Promise<DockAreaLayout>;
    zoomedGroup():Promise<number|null>;
    toggleZoom(group?:number|null):void;
    closePanel(panel:string):void;
    selectTab(group:number,index:number):void;
    setDockOpen(placement:DockPlacement,open:boolean):void;
    toggleDock(placement:DockPlacement):void;
    setDockSize(placement:DockPlacement,size:number):void;
    selectPanel(panel:string):void;
    addPanel(panel:string,placement?:DockPlacement | null,size?:number | null):void;
    movePanel(panel:string,target:DockTarget):void;
    removePanel(panel:string):void;
    splitAt(group:number,panel:string,side:DockSide):void;
  }
  export interface DockAreaProps extends Omit<ControlProps,"ref"|"children"> {
    ref?: (ref:DockAreaRef | undefined) => void;
    layout?:DockAreaLayout; defaultLayout?:DockAreaLayout;
    compact?:boolean; locked?:boolean;
    panels?: {id:string;closable?:boolean}[];
    onLayoutChange?:(event:{layout:DockAreaLayout})=>void;
    onDockOpenChange?:(event:{placement:DockPlacement;open:boolean})=>void;
    dockClass?:string; dockStyle?:Style;
    drawerClass?:string; drawerStyle?:Style;
    sheetClass?:string; sheetStyle?:Style;
    backdropClass?:string; backdropStyle?:Style;
    onPanelActiveChange?:(event:{panel:string;active:boolean})=>void;
    onPanelRemove?:(event:{panel:string})=>void;
    onZoomChange?:(event:{group:number|null;panel:string|null})=>void;
    renderTab?:(tab:DockTab)=>JSX.Element;
    renderTabBarPrefix?:(tab:DockTab)=>JSX.Element;
    renderToolbar?:(tab:DockTab)=>JSX.Element;
    renderHandle?:(handle:ResizeHandleContext)=>JSX.Element;
    handleClass?:string; handleStyle?:Style;
    handleThumbClass?:string; handleThumbStyle?:Style;
    handleAccessibilityLabel?:string;
    renderPanel?:(panel:{id:string})=>JSX.Element;
    renderDragPreview?:(tab:DockTab)=>JSX.Element;
    renderDropIndicator?:(drop:{group:number;side:DockSide|null})=>JSX.Element;
    groupClass?:string; groupStyle?:Style;
    tabClass?:string; tabStyle?:Style;
    tabBarClass?:string; tabBarStyle?:Style;
    contentClass?:string; contentStyle?:Style;
    dropIndicatorClass?:string; dropIndicatorStyle?:Style;
  }
  export function DockArea(props:DockAreaProps): JSX.Element;
  export interface NavStackState<R> {
    routes(): readonly R[];
    push(route:R):void;
    pop(count?:number):void;
    popToRoot():void;
    replace(route:R):void;
    setRoutes(routes:R[]):void;
    remove(route:R):void;
  }
  export function createNavStack<R>(routes:R[]):NavStackState<R>;
  export interface NavStackChangeEvent<R> { routes: readonly R[] }
  export interface NavStackProps<R> extends Omit<ControlProps,"onChange" | "children"> {
    state: NavStackState<R>;
    children: (route:R,index:()=>number) => JSX.Element;
    onChange?: (event:NavStackChangeEvent<R>) => void;
  }
  export function NavStack<R>(props:NavStackProps<R>): JSX.Element;
  interface NavigationShader {
    source: string;
    uniforms?: import("nsh").ShaderHostProps["uniforms"];
    duration?: number;
  }
  export type StatusBarForeground = "auto" | "light" | "dark";
  /** An attached page or dialog overrides only the fields it sets. */
  export interface StatusBar {
    foreground?: StatusBarForeground;
    hidden?: boolean;
    animated?: boolean;
  }
  export interface NavPageProps extends ControlProps {
    ios?: import("nsh").IOSNavPageHostProps;
    statusBar?: StatusBar;
    transitionShader?: NavigationShader;
    title?: string; header?: JSX.Element; children?: JSX.Element;
    headerLeft?: JSX.Element; headerRight?: JSX.Element; headerTitle?: JSX.Element;
    headerClass?: string; headerStyle?: {backgroundColor?:string; color?:string; tintColor?:string};
    headerVisible?: boolean; headerLargeTitle?: boolean; headerTransparent?: boolean;
    headerShadowVisible?: boolean; headerTitleAlign?: "left"|"center";
    headerBackgroundOnScroll?: boolean; headerBackVisible?: boolean; headerBackTitle?: string;
    popOnSwipe?: boolean; popOnBack?: boolean; animation?: "none"|"slide"|"default"|"fade"|"shared";
    onBackPress?: () => void; onDismiss?: () => void;
    onTransitionStart?: (e:{closing:boolean})=>void; onTransitionEnd?: (e:{closing:boolean})=>void;
    onGestureCancel?: (e:{closing:boolean})=>void;
  }
  export function NavPage(props:NavPageProps): JSX.Element;
  export type SplitColumnWidth = number | { min?: number; ideal?: number; max?: number };
  export type ColumnVisibility = "automatic" | "all" | "doubleColumn" | "detailOnly";
  export interface SplitViewProps extends ControlProps {
    sidebar: JSX.Element; content?: JSX.Element; detail: JSX.Element;
    sidebarWidth?: SplitColumnWidth; contentWidth?: SplitColumnWidth;
    columnVisibility?: ColumnVisibility;
    onColumnVisibilityChange?: (event: {columnVisibility: ColumnVisibility}) => void;
  }
  export function SplitView(props:SplitViewProps): JSX.Element;
  export interface ScrollbarMotion {
    idle?: number; enter?: number; exit?: number;
    entrance?: "fade" | "slideAndFade";
    thumbHoverEntrance?: "fade" | "slideAndFade";
  }
  export interface ScrollbarProps extends ControlProps {
    scroll: import("nsh").ViewRef | undefined;
    axis?: "vertical" | "horizontal";
    mode?: "always" | "hover" | "scrolling";
    motion?: ScrollbarMotion;
    minThumbLength?: number;
    thumbClass?: string;
    thumbStyle?: Style;
  }
  export interface ScrollbarLook {
    class?:string; style?:Style; thumbClass?:string; thumbStyle?:Style; accessibilityLabel?:string;
  }
  export interface ScrollbarTheme {
    vertical?: ScrollbarLook; horizontal?: ScrollbarLook;
    mode?: ScrollbarProps["mode"]; motion?: ScrollbarMotion; minThumbLength?: number;
  }
  export function Scrollbar(props: ScrollbarProps): JSX.Element;
  export namespace Scrollbar { function setTheme(theme?: ScrollbarTheme | null): void; }
  export interface LinkProps extends ControlProps {
    href?: string;
    title?: string;
    openWith?: "system" | "app";
    current?: boolean;
    onOpen?: (event: {href:string}) => void;
  }
  export function Link(props: LinkProps): JSX.Element;
  export interface ButtonProps extends ControlProps {
    selected?: boolean;
    selectedStyle?: Style;
    busy?: boolean;
    expanded?: boolean;
    hasPopup?: boolean;
  }
  export function Button(props: ButtonProps): JSX.Element;
  export type EmojiGroupId = "recent" | "smileysEmotion" | "peopleBody" | "animalsNature" | "foodDrink" |
    "travelPlaces" | "activities" | "objects" | "symbols" | "flags";
  export type EmojiSkinTone = "none" | "light" | "mediumLight" | "medium" | "mediumDark" | "dark";
  export interface EmojiAnnotation { emoji:string; label:string; keywords?: readonly string[]; }
  export type EmojiGroupLabels = Partial<Record<EmojiGroupId,string>>;
  export interface EmojiEntry {
    emoji:string; base:string; label:string; keywords:string[];
    group:EmojiGroupId; version:string; hasSkinTones:boolean;
  }
  export interface EmojiGroup { id:EmojiGroupId; label:string; first:string; }
  export interface EmojiPickerRef extends NodeRef {
    focus():void;
    highlight(emoji:string):void;
    scrollToGroup(group:EmojiGroupId,animated?:boolean):void;
    entry(emoji:string):Promise<EmojiEntry|null>;
    matchedCount():Promise<number>;
  }
  export interface EmojiPickerProps extends Omit<ControlProps,"ref" | "onSelect"> {
    ref?: ((ref:EmojiPickerRef)=>void) | import("nsh").Signal<EmojiPickerRef|null> | import("nsh").Signal<EmojiPickerRef|undefined>;
    query?: string; defaultQuery?: string; searchable?: boolean; placeholder?: string; autoFocus?: boolean;
    skinTone?: EmojiSkinTone; columns?: number; groups?: readonly EmojiGroupId[];
    recent?: readonly string[]; groupLabels?: EmojiGroupLabels; annotations?: readonly EmojiAnnotation[];
    emojiVersion?: string; searchAccessibilityLabel?: string;
    header?: JSX.Element; footer?: JSX.Element; empty?: JSX.Element; loading?: JSX.Element;
    searchPrefix?: JSX.Element; searchSuffix?: JSX.Element;
    searchBarClass?:string; searchBarStyle?:Style; searchClass?:string; searchStyle?:Style;
    listClass?:string; listStyle?:Style; rowClass?:string; rowStyle?:Style; itemClass?:string; itemStyle?:Style;
    groupClass?:string; groupStyle?:Style;
    renderItem?: (entry:EmojiEntry)=>JSX.Element; renderGroup?: (group:EmojiGroup)=>JSX.Element;
    onQueryChange?: (e:{query:string})=>void;
    onHighlightChange?: (e:{highlighted:EmojiEntry|null})=>void;
    onGroupChange?: (e:{group:EmojiGroupId})=>void;
    onSelect?: (e:{emoji:string;base:string;skinTone:EmojiSkinTone;label:string})=>void;
    onCancel?: ()=>void;
  }
  export function EmojiPicker(props:EmojiPickerProps): JSX.Element;
  export type ColorSpace = "rgb" | "hsb" | "hsl" | "oklch";
  export type ColorChannel = "red" | "green" | "blue" | "hue" | "saturation" | "lightness" | "brightness" | "chroma" | "alpha";
  export type ColorFormat = "hex" | ColorSpace;
  export interface ColorPickerEvent { value:string; formatted:string; }
  export interface ColorPickerProps extends Omit<ControlProps,"onChange"> {
    value?: import("nsh").Color;
    defaultValue?: import("nsh").Color;
    format?: ColorFormat;
    onChange?: (event:ColorPickerEvent)=>void;
    onChangeEnd?: (event:ColorPickerEvent)=>void;
  }
  export interface ColorFieldProps extends ControlProps {
    colorSpace?: ColorSpace;
    channel?: ColorChannel;
    format?: ColorFormat;
    placeholder?: string;
  }
  interface CheckerboardProps {
    checkerboardColor?: import("nsh").Color;
    checkerboardSize?: number;
  }
  export interface ColorSwatchProps extends Omit<ControlProps,"onPress">, CheckerboardProps {
    color?: import("nsh").Color;
    onPress?: (event:{color:string})=>void;
  }
  interface ColorThumbProps extends ControlProps {
    thumbClass?: string; thumbStyle?: Style; fillThumb?: boolean;
  }
  export interface ColorAreaProps extends ColorThumbProps { panelClass?: string; panelStyle?: Style; }
  export interface ColorSliderProps extends ColorThumbProps, CheckerboardProps {
    colorSpace?: ColorSpace; channel?: ColorChannel;
    axis?: "horizontal" | "vertical"; trackClass?: string; trackStyle?: Style;
  }
  export function ColorArea(props: ColorAreaProps): JSX.Element;
  export function ColorSlider(props: ColorSliderProps): JSX.Element;
  export interface ColorEyeDropperProps extends ControlProps { onPick?: (event:{color:string})=>void; }
  export function ColorEyeDropper(props:ColorEyeDropperProps): JSX.Element;
  export function ColorPicker(props:ColorPickerProps): JSX.Element;
  export function ColorField(props:ColorFieldProps): JSX.Element;
  export function ColorSwatch(props:ColorSwatchProps): JSX.Element;
  export interface CarouselProps extends Omit<ControlProps,"onChange" | "onDragStart" | "onDragEnd"> {
    index?: number;
    defaultIndex?: number;
    looping?: boolean;
    axis?: "horizontal" | "vertical";
    onChange?: (event: {index: number}) => void;
    onDragStart?: () => void;
    onDragEnd?: () => void;
  }
  export interface CarouselContentProps extends ControlProps {}
  export interface CarouselItemProps extends ControlProps {}
  export interface CarouselControlProps extends ControlProps {}
  export interface CarouselPaginationProps extends ControlProps {
    indicatorClass?: string;
    indicatorStyle?: Style;
  }
  export interface CarouselPaginationItemProps extends ControlProps { index: number; }
  export function Carousel(props: CarouselProps): JSX.Element;
  export function CarouselContent(props: CarouselContentProps): JSX.Element;
  export function CarouselItem(props: CarouselItemProps): JSX.Element;
  export function CarouselPrevious(props: CarouselControlProps): JSX.Element;
  export function CarouselNext(props: CarouselControlProps): JSX.Element;
  export function CarouselPagination(props: CarouselPaginationProps): JSX.Element;
  export function CarouselPaginationItem(props: CarouselPaginationItemProps): JSX.Element;
  export interface TabsProps extends ControlProps {
    orientation?: "horizontal" | "vertical";
    indicatorClass?: string;
    indicatorStyle?: Style;
  }
  export interface TabProps extends ControlProps {
    selected?: boolean;
    selectedStyle?: Style;
    accessibilityDescription?: string;
  }
  export interface RadioGroupProps extends ControlProps {
    axis?: "horizontal" | "vertical";
  }
  export interface RadioProps extends Omit<ControlProps, "onPress"> {
    checked?: boolean;
    checkedStyle?: Style;
    onChange?: (event: { checked: boolean }) => void;
  }
  export function Tabs(props: TabsProps): JSX.Element;
  export function Tab(props: TabProps): JSX.Element;
  export function RadioGroup(props: RadioGroupProps): JSX.Element;
  export function Radio(props: RadioProps): JSX.Element;
  export type Placement = "top" | "right" | "bottom" | "left";
  export type Align = "start" | "center" | "end";
  export type OpenChangeReason = "triggerPress" | "pressOutside" | "backdropPress" | "swipe" | "cancel" | "select" | "hover" | "focus" | "longPress" | "contextMenu" | "inputChange";
  interface PopupProps extends ComponentHostProps {
    open?: boolean;
    defaultOpen?: boolean;
    closeOnEscape?: boolean;
    onOpenChange?: (event: {open: boolean; reason: OpenChangeReason}) => void;
    onOpen?: () => void;
    onClose?: () => void;
    onCancel?: () => void;
    popupClass?: string;
    popupStyle?: Style;
    children?: JSX.Element;
  }
  export interface TooltipProps extends ComponentHostProps, Pick<PopupProps,"open" | "defaultOpen" | "onOpen" | "onClose" | "onOpenChange" | "children"> {
    placement?: Placement;
    align?: Align;
    offset?: number;
    margin?: number;
    delay?: number;
    disabled?: boolean;
    class?: string;
    style?: Style;
    startingClass?: string;
    startingStyle?: Style;
    endingClass?: string;
    endingStyle?: Style;
  }
  export function Tooltip(props: TooltipProps): JSX.Element;
  export interface PopoverProps extends PopupProps {
    popupStartingClass?: string;
    popupStartingStyle?: Style;
    popupEndingClass?: string;
    popupEndingStyle?: Style;
    trigger?: JSX.Element;
    anchor?: import("nsh").ViewRef | null;
    placement?: Placement;
    align?: Align;
    offset?: number;
    margin?: number;
    testID?: string;
    closeOnPressOutside?: boolean;
    onPosition?: (event: {placement: Placement; bounds: import("nsh").Measurement["bounds"]; available: import("nsh").Size}) => void;
  }
  export type ToastTransitionStatus = "starting"|"present"|"ending";
  export interface ToastMotion {
    duration?:number; exitDuration?:number; collapsedPeek?:number; expandedGap?:number;
    collapsedScaleStep?:number; collapsedVisible?:number;
  }
  export type SwipeDirection = "left"|"right"|"up"|"down";
  export type Anchor = "topLeft"|"topCenter"|"topRight"|"bottomLeft"|"bottomCenter"|"bottomRight"|"leftCenter"|"rightCenter";
  export interface ToastProps extends ControlProps {
    transitionStatus?:ToastTransitionStatus; startingClass?:string; endingClass?:string; swipingClass?:string;
    swipeDirection?:SwipeDirection|null; swipeThreshold?:number; onDismissRequest?:()=>void;
  }
  export function Toast(props:ToastProps): JSX.Element;
  export interface ToastStackProps extends ControlProps {
    placement?:Anchor; motion?:ToastMotion; closeOnEscape?:boolean;
    onExpandedChange?:(event:{expanded:boolean})=>void; onCancel?:()=>void;
  }
  export function ToastStack(props:ToastStackProps): JSX.Element;
  export interface ToastOptions { timeout?:number|null }
  export interface ToastEntry { id:string; value:unknown; status:ToastTransitionStatus }
  export interface ToastAdvance { changed:boolean; presented:string[]; ending:string[]; removed:ToastEntry[] }
  export class ToastManager {
    dispose(): void;
    [Symbol.dispose](): void;
    constructor(motion?:ToastMotion);
    push(id:string,value:unknown,options?:ToastOptions):unknown|null;
    dismiss(id:string):boolean;
    dismissAll():string[];
    advance(paused?:boolean):ToastAdvance;
    entries():ToastEntry[];
    visible(limit:number):ToastEntry[];
    get(id:string):unknown|null;
    len():number;
    isEmpty():boolean;
  }
  export interface HoverCardProps extends Omit<PopoverProps,"anchor"|"closeOnEscape"|"closeOnPressOutside"|"onCancel"> {
    openDelay?:number; closeDelay?:number;
  }
  export function HoverCard(props:HoverCardProps): JSX.Element;
  export function Popover(props: PopoverProps): JSX.Element;
  interface OptionParts {
    listClass?: string;
    listStyle?: Style;
    itemClass?: string;
    itemStyle?: Style;
    groupClass?: string;
    groupStyle?: Style;
    searchClass?: string;
    searchStyle?: Style;
    searchTestID?: string;
    searchAccessibilityLabel?: string;
    searchable?: boolean;
    placeholder?: string;
    defaultQuery?: string;
    query?: string;
    empty?: JSX.Element;
    onQueryChange?: (e: {query: string}) => void;
  }
  export interface SelectItem {
    value: string;
    title: string;
    disabled?: boolean;
    group?: string;
  }
  export interface SelectEntry extends SelectItem { index: number; disabled: boolean }
  export interface SelectGroup { title: string }
  export interface SelectProps extends OptionParts, MenuProps {
    accessibilityDescribedBy?:ViewProps["accessibilityDescribedBy"];
    items?: readonly SelectItem[];
    value?: string | null;
    defaultValue?: string;
    disabled?: boolean;
    accessibilityLabel?: string;
    cover?: boolean;
    cleanable?: boolean;
    clearButton?: JSX.Element;
    clearButtonClass?: string;
    clearButtonStyle?: Style;
    clearButtonAccessibilityLabel?: string;
    searchPlaceholder?: string;
    renderItem?: (entry: SelectEntry) => JSX.Element;
    renderGroup?: (group: SelectGroup) => JSX.Element;
    onChange?: (e: {value: string | null}) => void;
  }
  export function Select(props: SelectProps): JSX.Element;
  export interface ComboboxRef extends NodeRef { focus():void }
  export interface ComboboxProps extends Omit<SelectProps,"ref" | "trigger" | "cover" | "onChange" | "value" |
    "defaultValue" | "searchClass" | "searchStyle" | "searchable" | "searchAccessibilityLabel" |
    "searchTestID" | "searchPlaceholder"> {
    ref?:import("nsh").Ref<ComboboxRef>;
    value?:readonly string[];
    defaultValue?:readonly string[];
    multiple?:boolean;
    inputClass?:string;
    inputStyle?:import("nsh").InputStyle;
    inputTestID?:string;
    autoFocus?:boolean;
    footer?:JSX.Element;
    footerStyle?:Style;
    footerClass?:string;
    prefix?:JSX.Element;
    suffix?:JSX.Element;
    triggerButton?:JSX.Element;
    onChange?:(event:{value:string[]})=>void;
    onConfirm?:(event:{value:string[]})=>void;
  }
  export function Combobox(props:ComboboxProps): JSX.Element;
  export interface CommandItem {
    id: string;
    label: string;
    keywords?: readonly string[];
    group?: string;
    shortcut?: string;
    disabled?: boolean;
    checked?: boolean;
  }
  export interface CommandEntry extends CommandItem {
    index: number;
    disabled: boolean;
    shortcutLabel?: string;
  }
  export interface CommandGroup { heading: string }
  export interface TreeItem {
    id: string;
    label: string;
    children?: readonly TreeItem[];
    expandable?: boolean;
    disabled?: boolean;
  }
  export interface TreeEntry {
    id: string;
    label: string;
    depth: number;
    folder: boolean;
    disabled: boolean;
  }
  export interface TreeRef extends NodeRef {
    focus(): void;
    revealItem(id: string): void;
  }
  export interface TreeProps extends Omit<ComponentHostProps,"ref"> {
    ref?: import("nsh").Ref<TreeRef>;
    items: readonly TreeItem[];
    expanded?: readonly string[];
    defaultExpanded?: readonly string[];
    selected?: string | null;
    defaultSelected?: string | null;
    disabled?: boolean;
    reveal?: boolean;
    header?: JSX.Element;
    empty?: JSX.Element;
    listClass?: string;
    listStyle?: Style;
    itemClass?: string;
    itemStyle?: import("nsh").TextStyle;
    renderItem?: (item:TreeEntry) => JSX.Element;
    onExpandedChange?: (event:{expanded:string[]}) => void;
    onSelectedChange?: (event:{selected:string}) => void;
    onExpand?: (event:{id:string}) => void;
    onCollapse?: (event:{id:string}) => void;
    onAction?: (event:{id:string}) => void;
  }
  export function Tree(props: TreeProps): JSX.Element;
  export interface CommandRef extends NodeRef {
    focus(): void;
    highlight(id: string): void;
    matchedCount(): Promise<number>;
  }
  export interface CommandProps extends OptionParts, Omit<ComponentHostProps,"ref"> {
    ref?: import("nsh").Ref<CommandRef>;
    items?: readonly CommandItem[];
    header?: JSX.Element;
    footer?: JSX.Element;
    searchBarClass?: string;
    searchBarStyle?: Style;
    searchPrefix?: JSX.Element;
    searchSuffix?: JSX.Element;
    separator?: boolean;
    separatorClass?: string;
    separatorStyle?: Style;
    filterable?: boolean;
    loading?: boolean;
    autoFocus?: boolean;
    renderItem?: (entry: CommandEntry) => JSX.Element;
    renderGroup?: (group: CommandGroup) => JSX.Element;
    onHighlightChange?: (e: {highlighted: string | null}) => void;
    onSelect?: (e: {id: string}) => void;
    onCancel?: () => void;
  }
  export function Command(props: CommandProps): JSX.Element;
  export interface MenuButtonItem {
    id: string;
    label: string;
    subtitle?: string;
    icon?: string;
    svg?: string;
    checked?: boolean;
    disabled?: boolean;
    destructive?: boolean;
    items?: readonly MenuButtonItem[];
    inline?: boolean;
    singleSelection?: boolean;
  }
  export interface MenuBarProps extends ComponentHostProps {
    titleClass?: string;
    popupClass?: string;
    itemClass?: string;
    shortcutClass?: string;
    checkClass?: string;
    separatorClass?: string;
  }
  export function MenuBar(props:MenuBarProps): JSX.Element;
  export interface MenuButtonProps extends ControlProps {
    items?: readonly MenuButtonItem[];
    title?: string;
    onSelect?: (event:{id:string}) => void;
  }
  export function MenuButton(props:MenuButtonProps): JSX.Element;
  export type MenuPresentation = "auto" | "popover" | "sheet";
  export interface MenuProps extends PopoverProps, SheetGrabberProps {
    presentation?: MenuPresentation;
    class?: string;
    style?: Style;
    backdropClass?: string;
    backdropStyle?: Style;
  }
  export interface MenuItemProps extends Omit<ControlProps,"onPress"|"role"> {
    onSelect?: () => void;
    closeOnSelect?: boolean;
    checked?: boolean;
    destructive?: boolean;
    accessibilityDescription?: string;
    role?: "menuitem" | "menuitemcheckbox" | "menuitemradio";
    checkedStyle?: Style;
    indicator?: JSX.Element;
    indicatorClass?: string;
    indicatorStyle?: Style;
  }
  export interface ContextMenuProps extends Omit<MenuProps,"align" | "placement" | "anchor" | "defaultOpen"> {
    items?: readonly MenuButtonItem[];
    title?: string;
    onSelect?: (event:{id:string}) => void;
    disabled?: boolean;
  }
  export function ContextMenu(props: ContextMenuProps): JSX.Element;
  export interface SubmenuProps extends ComponentHostProps, Pick<PopupProps, "open" | "onOpenChange" | "children"> {
    trigger?: JSX.Element;
    disabled?: boolean;
    offset?: number;
    back?: JSX.Element;
  }
  export function Submenu(props: SubmenuProps): JSX.Element;
  export function Menu(props: MenuProps): JSX.Element;
  export function MenuItem(props: MenuItemProps): JSX.Element;
  export function MenuSeparator(props: ViewProps): JSX.Element;
  interface SheetGrabberProps {
    grabber?: boolean;
    grabberClass?: string;
    grabberStyle?: Style;
    grabberContent?: JSX.Element;
    grabberAccessibilityLabel?: string;
  }
  export interface SheetProps extends PopupProps, SheetGrabberProps {
    detents?: readonly SheetDetent[];
    detent?: SheetDetent;
    defaultDetent?: SheetDetent;
    onDetentChange?: (event:{detent:SheetDetent}) => void;
    autoFocus?: boolean;
    testID?: string;
    side?: Placement;
    accessibilityLabel?: string;
    backdropTestID?: string;
    backdropClass?: string;
    backdropStyle?: Style;
    closeOnBackdropPress?: boolean;
    closeOnSwipe?: boolean;
    footer?: JSX.Element;
    footerClass?: string;
    footerStyle?: Style;
  }
  export function Sheet(props: SheetProps): JSX.Element;
  export type DialogChangeReason = "cancel" | "backdropPress" | "swipe";
  export type SheetDetent = "medium" | "large" | {height:number} | {fraction:number};
  export type DialogOrientation = "portrait" | "portrait-upside-down" | "landscape" | "landscape-left" | "landscape-right";
  export interface DialogProps {
    statusBar?: StatusBar;
    transitionShader?: NavigationShader;
    autoFocus?: boolean;
    presentation?: "fullScreen" | "pageSheet" | "formSheet";
    closeOnSwipe?: boolean;
    supportedOrientations?: readonly DialogOrientation[];
    ios?: {supportedOrientations?: readonly DialogOrientation[]};
    detents?: readonly SheetDetent[];
    detent?: SheetDetent;
    defaultDetent?: SheetDetent;
    largestUndimmedDetent?: SheetDetent;
    grabber?: boolean;
    onDetentChange?:(event:{detent:SheetDetent})=>void;
    testID?: string;
    open?: boolean;
    class?: string;
    style?: Style;
    role?: "dialog" | "alertdialog";
    accessibilityLabel?: string;
    accessibilityHint?: string | null;
    accessibilityDescription?: string;
    animation?: "slide" | "fade" | "none";
    backdropStyle?: Style;
    backdropClass?: string;
    backdropTestID?: string;
    closeOnEscape?: boolean;
    closeOnBackdropPress?: boolean;
    onOpen?: () => void;
    onClose?: () => void;
    onCancel?: () => void;
    onOpenChange?: (event: { open: boolean; reason: DialogChangeReason }) => void;
    children?: JSX.Element;
  }
  export function Dialog(props: DialogProps): JSX.Element;
  export type AlertDialogRole = "default" | "cancel" | "destructive";
  export type AlertDialogPresentation = "alert" | "actionSheet";
  export interface AlertDialogAction {
    id: string;
    label: string;
    role?: AlertDialogRole;
  }
  export interface AlertDialogInput {
    defaultValue?: string;
    placeholder?: string | null;
    selectTextOnFocus?: boolean;
    required?: boolean;
  }
  export interface AlertDialogOptions {
    title?: string | null;
    description?: string | null;
    actions: readonly AlertDialogAction[];
    presentation?: AlertDialogPresentation;
    closeOnEscape?: boolean | null;
    closeOnBackdropPress?: boolean | null;
    input?: AlertDialogInput | null;
  }
  export interface AlertDialogResult {
    action: string | null;
    value: string | null;
  }
  export const AlertDialog: { show(options: AlertDialogOptions): Promise<AlertDialogResult> };
  export type ResizeHandleState = "idle" | "hovered" | "pressed" | "dragging";
  export interface ResizeHandleContext {
    index: number;
    axis: "horizontal" | "vertical";
    state: ResizeHandleState;
  }
  export interface ResizablePanelGroupProps extends ControlProps {
    axis?: "horizontal" | "vertical";
    handleClass?: string;
    handleStyle?: Style;
    handleThumbClass?: string;
    handleThumbStyle?: Style;
    handleAccessibilityLabel?: string;
    renderHandle?: (handle: ResizeHandleContext) => JSX.Element;
    onResize?: (event: {sizes: number[]}) => void;
  }
  export interface ResizablePanelProps extends ControlProps {
    size?: number;
    minSize?: number;
    maxSize?: number;
    fixed?: boolean;
    visible?: boolean;
    onResize?: (event: {size: number}) => void;
  }
  export function ResizablePanelGroup(props: ResizablePanelGroupProps): JSX.Element;
  export function ResizablePanel(props: ResizablePanelProps): JSX.Element;
  export type SliderValue = number | [number, number];
  export type SliderScale = "linear" | "logarithmic";
  export interface SliderThumbContext { start:boolean }
  export type SliderThumb = "start" | "end";
  export interface SliderRef extends NodeRef { focus(thumb?:SliderThumb):void }
  export interface SliderProps extends Omit<ControlProps, "onPress" | "ref"> {
    ref?:import("nsh").Ref<SliderRef>;
    renderThumb?:(thumb:SliderThumbContext)=>JSX.Element;
    value?: SliderValue;
    defaultValue?: SliderValue;
    min?: number;
    max?: number;
    step?: number;
    scale?: SliderScale;
    axis?: "horizontal" | "vertical";
    startAccessibilityLabel?: string;
    trackClass?: string;
    trackStyle?: Style;
    indicatorClass?: string;
    indicatorStyle?: Style;
    rangeClass?: string;
    rangeStyle?: Style;
    thumbClass?: string;
    thumbStyle?: Style;
    onChange?: (event: { value: SliderValue }) => void;
    onChangeEnd?: (event: { value: SliderValue }) => void;
  }
  export function Slider(props: SliderProps): JSX.Element;
  export interface SwitchProps extends ControlProps {
    checked?: boolean;
    checkedStyle?: Style;
    onChange?: (event: { checked: boolean }) => void;
    trackClass?: string;
    trackStyle?: Style;
    thumbClass?: string;
    thumbStyle?: Style;
    thumb?: JSX.Element;
  }
  export function Switch(props: SwitchProps): JSX.Element;
  export type AvatarStatus = "idle" | "loading" | "loaded" | "error";
  export interface AvatarProps extends ControlProps {
    src?: string | import("nsh").ImageAsset;
    name?: string;
    fallback?: JSX.Element;
    fallbackDelay?: number;
    imageClass?: string;
    imageStyle?: Style;
    fallbackClass?: string;
    fallbackStyle?: Style;
    onStatusChange?: (event:{status:AvatarStatus}) => void;
  }
  export interface AvatarGroupProps extends ControlProps {
    limit?: number;
    total?: number;
    overflow?: JSX.Element;
    overflowClass?: string;
    overflowStyle?: Style;
    overflowAccessibilityLabel?: string;
  }
  export function Avatar(props:AvatarProps): JSX.Element;
  export function AvatarGroup(props:AvatarGroupProps): JSX.Element;
  export interface TitleBarProps extends ControlProps {}
  export function TitleBar(props:TitleBarProps): JSX.Element;
  export interface ToolbarProps extends ControlProps { axis?:"horizontal"|"vertical" }
  export interface ToolbarGroupProps extends ControlProps {}
  export interface ToolbarSeparatorProps extends ControlProps {}
  export interface ToggleGroupProps extends ControlProps { axis?:"horizontal"|"vertical" }
  export interface ToggleProps extends Omit<ControlProps,"onChange"> {
    pressed?:boolean; onChange?:(event:{pressed:boolean})=>void;
  }
  export function Toolbar(props:ToolbarProps): JSX.Element;
  export function ToolbarGroup(props:ToolbarGroupProps): JSX.Element;
  export function ToolbarSeparator(props:ToolbarSeparatorProps): JSX.Element;
  export function ToggleGroup(props:ToggleGroupProps): JSX.Element;
  export function Toggle(props:ToggleProps): JSX.Element;
  export interface CheckboxProps extends Omit<ControlProps,"onChange"> {
    checked?:boolean; indeterminate?:boolean; invalid?:boolean;
    indicator?:JSX.Element; indicatorClass?:string; indicatorStyle?:Style;
    onChange?:(event:{checked:boolean})=>void;
  }
  export function Checkbox(props:CheckboxProps): JSX.Element;
  export interface ProgressProps extends ControlProps {
    value?: number;
    indeterminate?: boolean;
    trackClass?: string;
    trackStyle?: Style;
    indicatorClass?: string;
    indicatorStyle?: Style;
  }
  export function Progress(props: ProgressProps): JSX.Element;
}

declare module "nsh/desktop" {
  import type { JSX, Size } from "nsh";
  export const isAvailable: boolean;
  /** Open a granted absolute path in its default application. */
  export function openPath(path: string): Promise<void>;
  /** Select a granted absolute path in Finder. */
  export function revealPath(path: string): Promise<void>;
  /** Move a writable path to the Trash and return its destination if available. */
  export function moveToTrash(path: string): Promise<string | null>;
  export interface SaveFileFilter {
    name: string;
    extensions: string[];
  }
  export interface PickSavePathOptions {
    fileName?: string;
    filters?: SaveFileFilter[];
    title?: string;
    buttonLabel?: string;
    directory?: string;
  }
  /** Returns the chosen absolute path or null on cancellation. Writing still requires fs.write. */
  export function pickSavePath(options?: PickSavePathOptions): Promise<string | null>;
  export type QuitMode = "platform" | "lastWindowClosed" | "explicit";
  export interface QuitRequestOptions {
    mainWindowClose?: boolean;
    system?: boolean;
  }
  export interface ApplicationModule {
    /** Quit cleanup listeners run concurrently with a shared 200 ms deadline. */
    on(event: "reopen" | "lastWindowClosed" | "quitRequest" | "quit", listener: () => void): () => void;
    on(event: "openFiles", listener: (files: {paths: string[]}) => void): () => void;
    setQuitMode(mode: QuitMode): void;
    /** Replaces both flags and cancels any pending request. Requires a quitRequest listener. */
    setQuitRequestOptions(options: QuitRequestOptions): void;
    /** Decline a pending request, including an intercepted system logout. Use quit() to approve. */
    cancelQuitRequest(): void;
    /** Returns false when unsupported, ungranted or awaiting user approval. */
    launchAtLogin(): Promise<boolean>;
    /** For packaged applications. Only call in response to a user preference change. */
    setLaunchAtLogin(enabled: boolean): Promise<void>;
    /** Standalone app only. Relaunches with its original arguments after quit cleanup. */
    restart(): void;
    quit(): void;
  }
  export const Application: ApplicationModule;
  export type MenuRole = "about" | "hide" | "hideOthers" | "showAll" | "quit" | "undo" | "redo" |
    "cut" | "copy" | "paste" | "selectAll" | "minimize" | "zoom" | "toggleFullScreen" | "close";
  export type MenuItem = {type:"separator"} | {
    destructive?: boolean;
    label?: string;
    role?: MenuRole;
    shortcut?: string;
    when?: "always" | "auto" | "notEditing";
    checked?: boolean;
    disabled?: boolean;
    symbol?: string;
    icon?: import("nsh").ImageAsset | string;
    inline?: boolean;
    submenu?: readonly (MenuItem | null | undefined | false)[];
    onSelect?: () => void;
  }
  export const Menu: {
    setApplicationMenu(items: readonly (MenuItem | null | undefined | false)[] | null): void;
    popup(items: readonly (MenuItem | null | undefined | false)[], at?: {x:number; y:number}): Promise<void>;
    perform(role: MenuRole): void;
    setMenuBar(mode: "shown" | "autoHide"): void;
  };
  export interface GlobalShortcutModule {
    register(shortcut:string, onPress:() => void): Promise<boolean>;
    unregister(shortcut:string): void;
    unregisterAll(): void;
  }
  export const GlobalShortcut: GlobalShortcutModule;
  export interface TrayClickEvent { bounds: DisplayBounds | null }
  export interface TrayTitleRun { text: string; color?: string }
  export interface TrayOptions {
    icon?: import("nsh").ImageAsset | string;
    tooltip?: string;
    title?: readonly TrayTitleRun[];
    titlePlacement?: "right" | "left";
    menu?: readonly (MenuItem | null | undefined | false)[];
    onClick?: (event: TrayClickEvent) => void;
  }
  export interface TrayModule { set(options: TrayOptions | null): void }
  export const Tray: TrayModule;
  export interface DisplayBounds { origin: { x: number; y: number }; size: Size }
  export interface Display {
    id: string;
    name: string;
    bounds: DisplayBounds;
    visibleBounds: DisplayBounds;
    primary: boolean;
    scaleFactor: number;
    refreshRate: number | null;
    cutouts: DisplayBounds[];
  }
  export function displays(): Display[];
  export interface TitleBarArea { height: number; left: number; right: number }
  export type WindowKind = "normal" | "dialog" | "panel" | "popup" | "overlay";
  export type WindowLevel = "normal" | "floating" | "aboveDock" | "desktopIcon" | "screenSaver";
  export type WindowMode = "normal" | "maximized" | "fullScreen";
  export type WindowPointerEvents = "auto" | "none" | "box-none";
  export interface WindowPlacement { mode: WindowMode; bounds: DisplayBounds }
  export interface WindowState {
    mode: WindowMode;
    minimized: boolean;
    visible: boolean;
    focused: boolean;
    bounds: DisplayBounds;
    contentBounds: DisplayBounds;
    placement: WindowPlacement;
    display: Display | null;
  }
  export type DisplayId = string;
  export type Backdrop = "none" | "window" | "sidebar" | "popover" | "hud";
  export type ProgressState = "normal" | "indeterminate" | "paused" | "error";
  export interface WindowProgress { value?: number | null; state?: ProgressState }
  export interface WindowAttributes {
    sizeToContent?: boolean | "width" | "height";
    maximizable?: boolean;
    taskbar?: boolean;
    backdrop?: Backdrop;
    progress?: WindowProgress | null;
    title?: string;
    minSize?: Size | null;
    maxSize?: Size | null;
    titleBar?: { style: "system" | "hidden"; height?: number; controlsOffset?: {x:number;y:number} | null };
    frame?: "default" | "none";
    transparent?: boolean;
    shadow?: boolean;
    focusable?: boolean;
    activate?: boolean;
    closable?: boolean;
    minimizable?: boolean;
    movable?: boolean;
    resizable?: boolean;
    level?: WindowLevel;
    pointerEvents?: WindowPointerEvents;
    workspaces?: "all" | "current";
    closeOnPress?: boolean;
    closeOnEscape?: boolean;
    closeOnBlur?: boolean;
  }
  export interface WindowOptions extends WindowAttributes {
    id: string;
    kind?: WindowKind;
    parent?: WindowRef | string;
    modal?: boolean;
    defaultMode?: WindowMode;
    defaultSize?: Size;
    defaultPosition?: DisplayBounds["origin"] | "center" | "parentCenter";
    restoreBounds?: boolean;
  }
  export type CloseReason = "closeButton" | "shortcut" | "menu" | "taskbar" | "system";
  export type WindowCloseCause = "closePress" | "escape" | "blur" | "parentClose" | "close";
  export interface WindowEvents {
    close: void;
    closePress: {reason: CloseReason};
    focusChange: {focused: boolean};
    boundsChange: {bounds: DisplayBounds};
    displayChange: {display: Display};
    modeChange: {mode: WindowMode; minimized: boolean};
  }
  export interface WindowRef {
    readonly id: string;
    readonly main: boolean;
    readonly parent: WindowRef | null;
    titleBar(): TitleBarArea;
    state(): WindowState | null;
    set(patch: WindowAttributes): void;
    show(): void;
    hide(): void;
    center(options?: {display?:DisplayId}): void;
    focus(): void;
    close(): void;
    minimize(): void;
    restore(): void;
    setMode(mode: WindowMode): void;
    setBounds(bounds: {origin?: Partial<DisplayBounds["origin"]>; size?: Partial<Size>; animated?: boolean}): void;
    setPlacement(placement: WindowPlacement): void;
    requestAttention(options?: {critical?: boolean}): void;
    on<K extends keyof WindowEvents>(event: K, fn: (value: WindowEvents[K]) => void): () => void;
  }
  export interface WindowProps extends WindowOptions {
    open?: boolean;
    defaultOpen?: boolean;
    onOpenChange?: (event: {open: boolean; reason: WindowCloseCause}) => void;
    onClosePress?: (event: WindowEvents["closePress"]) => void;
    onFocusChange?: (event: WindowEvents["focusChange"]) => void;
    onModeChange?: (event: WindowEvents["modeChange"]) => void;
    onBoundsChange?: (event: WindowEvents["boundsChange"]) => void;
    onDisplayChange?: (event: WindowEvents["displayChange"]) => void;
    ref?: (win: WindowRef) => void;
    children?: JSX.Element | (() => JSX.Element);
  }
  export function Window(props: WindowProps): JSX.Element;
  export namespace Window {
    function get(id: string): WindowRef | null;
    function open(component: () => JSX.Element, options: WindowOptions): WindowRef;
  }
  export function currentWindow(): WindowRef;
  export function windows(): WindowRef[];
  export function focusedWindow(): WindowRef | null;
  export function windowState(): WindowState | null;
  export function titleBar(): TitleBarArea;
}

declare module "path" {
  export const sep: "/", delimiter: ":";
  export function join(...parts: string[]): string;
  export function resolve(...parts: string[]): string;
  export function relative(from: string, to: string): string;
  export function normalize(path: string): string;
  export function isAbsolute(path: string): boolean;
  export function dirname(path: string): string;
  export function basename(path: string, suffix?: string): string;
  export function extname(path: string): string;
  export interface ParsedPath { root: string; dir: string; base: string; ext: string; name: string }
  export function parse(path: string): ParsedPath;
  export function format(parts: Partial<ParsedPath>): string;
  const path: { sep: typeof sep; delimiter: typeof delimiter; join: typeof join; resolve: typeof resolve;
    relative: typeof relative; normalize: typeof normalize; isAbsolute: typeof isAbsolute;
    dirname: typeof dirname; basename: typeof basename; extname: typeof extname; parse: typeof parse; format: typeof format };
  export default path;
}
declare module "os" {
  export const EOL: "\n";
  export function platform(): string;
  export function arch(): string;
  export function homedir(): string;
  const os: { EOL: typeof EOL; platform: typeof platform; arch: typeof arch; homedir: typeof homedir };
  export default os;
}
declare var process: typeof import("process").default;
declare module "process" {
  export const platform: string, arch: string, dataDir: string | null, cacheDir: string | null;
  export interface RunOptions { cwd?: string; timeoutMs?: number }
  export type Stdin = "pipe" | "null";
  export interface SpawnOptions extends RunOptions { stdin?: Stdin; lines?: boolean }
  export interface ExitResult { code: number | null; signal: string | null; error?: string; errorCode?: string }
  export interface CommandOutput { code: number | null; signal: string | null; stdout: string; stderr: string }
  export type OutputEvent = "stdout" | "stderr";
  export type ExitEvent = "exit";
  export type ChildEvent = OutputEvent | ExitEvent;
  export class ChildProcess {
    dispose(): void;
    [Symbol.dispose](): void;
    private constructor();
    readonly pid: number;
    on(event: OutputEvent, handler: (text: string) => void): this;
    on(event: ExitEvent, handler: (result: ExitResult) => void): this;
    write(text: string): void;
    end(): void;
    kill(): void;
  }
  export function run(command: string, args?: string[], options?: RunOptions): Promise<CommandOutput>;
  export function spawn(command: string, args?: string[], options?: SpawnOptions): ChildProcess;
  export const logFile: string | null, env: Record<string, string | undefined>;
  export function nextTick<T extends unknown[]>(fn: (...args: T) => void, ...args: T): void;
  export function exit(code?: number): void;
  const process: { platform: string; arch: string; dataDir: string | null; cacheDir: string | null;
    run: typeof run; spawn: typeof spawn; ChildProcess: typeof ChildProcess;
    logFile: string | null; readonly env: typeof env; nextTick: typeof nextTick; exit: typeof exit };
  export default process;
}

declare module "nsh/picker" {
  export { Picker, PickFileFilter, PickFilesOptions, PickImagesOptions, PickFormat, PickedFile, PickedImage } from "nsh";
}
declare module "nsh/clipboard" {
  export { Clipboard, ClipboardItem, ClipboardImage, ClipboardWrite } from "nsh";
}
declare module "nsh/accessibility" { export { announce, setAccessibilityFocus, reduceMotion, screenReaderEnabled } from "nsh"; }
declare module "nsh/web" {
  export interface HeadMeta { name?: string; property?: string; content: string }
  export interface HeadProps {
    title?: string; description?: string; canonical?: string; lang?: string;
    meta?: HeadMeta[]; jsonLd?: object;
  }
  export function Head(props: HeadProps): JSX.Element;
}
declare module "nsh/ios" { export { InputAccessoryView, InputAccessoryViewProps } from "nsh/mobile" }
declare module "nsh/android" { export { BackHandler, BackHandlerModule, BackListeners, BackProgressEvent } from "nsh/mobile" }
declare module "nsh/mobile" {
  export const isAvailable: boolean;
  export interface InputAccessoryViewProps {
    nativeID: string; class?: string; style?: import("nsh").ViewProps["style"]; children?: JSX.Element;
  }
  export function InputAccessoryView(props: InputAccessoryViewProps): JSX.Element;
  export interface BackProgressEvent {
    phase: "start" | "move" | "end" | "cancel"; progress: number; edge?: "left" | "right";
  }
  export interface BackListeners {
    on(event: "press", listener: () => boolean | void): () => void;
    on(event: "progress", listener: (event: BackProgressEvent) => void): () => void;
  }
  export interface BackHandlerModule { exitApp(): void }
  export const BackHandler: BackHandlerModule & BackListeners;
  export type TabIcon = JSX.Element;
  export function Icon(props: {symbol: string; svg?: string} | {svg: string; symbol?: string}): TabIcon;
  export interface TabBarItem {
    title: string; icon?: string | TabIcon; selectedIcon?: string | TabIcon; badge?: string;
  }
  export interface TabBarProps extends Omit<import("nsh").ViewProps,"children"> {
    items?: TabBarItem[]; selectedIndex?: number; hidden?: boolean;
    onChange?: (event: {index:number}) => void;
  }
  export function TabBar(props: TabBarProps): JSX.Element;
  export type HapticImpact = "light" | "medium" | "heavy" | "soft" | "rigid";
  export type HapticNotification = "success" | "warning" | "error";
  export interface HapticsModule {
    selection(): void;
    impact(style?: HapticImpact): void;
    notification(kind?: HapticNotification): void;
  }
  export const Haptics: HapticsModule;
  export interface AppSettingsResult { opened: boolean }
  export const AppSettings: {
    available(): Promise<boolean>;
    open(): Promise<AppSettingsResult>;
  };
}
declare module "nsh/device" {
  export {
    openUrl, OpenUrlResult, platform, PlatformInfo, PlatformSelectSpec, OS, Size, SizeClass, Bounds,
    ReservedRegion, horizontalSizeClass, verticalSizeClass, windowSize, pixelRatio, reservedRegions,
    colorScheme, setColorScheme, ColorScheme, fpsEnabled, perfStats, PerfStats, inputModality,
    NetworkKind, CellularDataState, NetworkState, network, lifecycle, wakeCount, accentColor,
    InputModality, locale, localeSettings, LocaleSettings, fontScale, setFontScale, shadersAvailable
  } from "nsh";
}
declare module "nsh/keymap" {
  export { keymap, Keymap, KeyBindingOptions, ActionEvent, KeymapSection } from "nsh";
}
declare module "fs/promises" {
  export class Stats {
    private constructor();
    readonly size: number;
    readonly mode: number;
    readonly mtimeMs: number;
    readonly atimeMs: number;
    readonly birthtimeMs: number;
    readonly mtime: Date;
    readonly atime: Date;
    readonly birthtime: Date;
    isFile(): boolean;
    isDirectory(): boolean;
    isSymbolicLink(): boolean;
  }
  export class Dirent {
    private constructor();
    readonly name: string;
    isDirectory(): boolean;
  }
  export function readFile(path: string): Promise<Uint8Array>;
  export function readFile(path: string, encoding: "utf8" | "utf-8" | {encoding: "utf8" | "utf-8"}): Promise<string>;
  export function writeFile(path: string, data: string | Uint8Array): Promise<void>;
  export function exists(path: string): Promise<boolean>;
  export function mkdir(path: string, options?: {recursive?: boolean; mode?: number}): Promise<void>;
  export function readdir(path: string, options: {withFileTypes: true}): Promise<Dirent[]>;
  export function readdir(path: string, options?: {withFileTypes?: false}): Promise<string[]>;
  export function stat(path: string): Promise<Stats>;
  export function lstat(path: string): Promise<Stats>;
  export function readlink(path: string): Promise<string>;
  export function unlink(path: string): Promise<void>;
  export function rmdir(path: string): Promise<void>;
  export function rename(from: string, to: string): Promise<void>;
  const fs: { readFile: typeof readFile; writeFile: typeof writeFile; exists: typeof exists;
    mkdir: typeof mkdir; readdir: typeof readdir; stat: typeof stat; lstat: typeof lstat;
    readlink: typeof readlink; unlink: typeof unlink; rmdir: typeof rmdir; rename: typeof rename;
    Stats: typeof Stats; Dirent: typeof Dirent };
  export default fs;
}

interface Buffer extends Uint8Array<ArrayBuffer> {
  toString(encoding?: string, start?: number, end?: number): string;
  subarray(start?: number, end?: number): Buffer;
  slice(start?: number, end?: number): Buffer;
}
interface BufferConstructor {
  new(size: number): Buffer;
  from(input: string, encoding?: string): Buffer;
  from(input: ArrayLike<number>): Buffer;
  from(input: ArrayBufferLike, offset?: number, length?: number): Buffer;
  isBuffer(value: unknown): value is Buffer;
  isEncoding(encoding: string): encoding is import("buffer").BufferEncoding;
  alloc(size: number, fill?: string | Uint8Array | number, encoding?: import("buffer").BufferEncoding): Buffer;
  allocUnsafe(size: number): Buffer;
  allocUnsafeSlow(size: number): Buffer;
  concat(list: readonly Uint8Array[], totalLength?: number): Buffer;
  byteLength(input: string | ArrayBufferLike | ArrayBufferView, encoding?: string): number;
}
declare function btoa(data:string): string;
declare function atob(data:string): string;
declare const Buffer: BufferConstructor;
declare module "url" {
  export type URL = globalThis.URL;
  export type URLSearchParams = globalThis.URLSearchParams;
  export const URL: typeof globalThis.URL;
  export const URLSearchParams: typeof globalThis.URLSearchParams;
  export interface URLFormatOptions {
    auth?: boolean; search?: boolean; fragment?: boolean; unicode?: boolean;
  }
  export function domainToASCII(domain: string): string;
  export function domainToUnicode(domain: string): string;
  export function pathToFileURL(path: string): URL;
  export function fileURLToPath(input: URL | string): string;
  export function format(input: URL | string, options?: URLFormatOptions): string;
  export function urlToHttpOptions(input: URL | string): {
    protocol:string; hostname:string; port?:string; hash?:string; search?:string;
    pathname:string; path:string; href:string; auth?:string;
  };
  const url: {
    URL: typeof URL; URLSearchParams: typeof URLSearchParams;
    domainToASCII: typeof domainToASCII; domainToUnicode: typeof domainToUnicode;
    pathToFileURL: typeof pathToFileURL; fileURLToPath: typeof fileURLToPath;
    format: typeof format; urlToHttpOptions: typeof urlToHttpOptions;
  };
  export default url;
}
declare module "zlib" {
  import { Buffer } from "buffer";
  export interface BrotliOptions { maxOutputLength?: number }
  export interface ZlibOptions extends BrotliOptions { level?: number }
  export interface ZstdOptions extends ZlibOptions {}
  export type InputType = string | ArrayBuffer | ArrayBufferView;
  export type CompressCallback = (error: Error | null, result: Buffer) => void;
  interface Codec<Options> {
    (input: InputType, callback: CompressCallback): void;
    (input: InputType, options: Options, callback: CompressCallback): void;
  }
  export const deflate: Codec<ZlibOptions>;
  export function deflateSync(input: InputType, options?: ZlibOptions): Buffer;
  export const inflate: Codec<ZlibOptions>;
  export function inflateSync(input: InputType, options?: ZlibOptions): Buffer;
  export const deflateRaw: Codec<ZlibOptions>;
  export function deflateRawSync(input: InputType, options?: ZlibOptions): Buffer;
  export const inflateRaw: Codec<ZlibOptions>;
  export function inflateRawSync(input: InputType, options?: ZlibOptions): Buffer;
  export const gzip: Codec<ZlibOptions>;
  export function gzipSync(input: InputType, options?: ZlibOptions): Buffer;
  export const gunzip: Codec<ZlibOptions>;
  export function gunzipSync(input: InputType, options?: ZlibOptions): Buffer;
  export const brotliCompress: Codec<BrotliOptions>;
  export function brotliCompressSync(input: InputType, options?: BrotliOptions): Buffer;
  export const brotliDecompress: Codec<BrotliOptions>;
  export function brotliDecompressSync(input: InputType, options?: BrotliOptions): Buffer;
  export const zstdCompress: Codec<ZstdOptions>;
  export function zstdCompressSync(input: InputType, options?: ZstdOptions): Buffer;
  export const zstdDecompress: Codec<ZstdOptions>;
  export function zstdDecompressSync(input: InputType, options?: ZstdOptions): Buffer;
  const zlib: {
    deflate: typeof deflate; deflateSync: typeof deflateSync;
    inflate: typeof inflate; inflateSync: typeof inflateSync;
    deflateRaw: typeof deflateRaw; deflateRawSync: typeof deflateRawSync;
    inflateRaw: typeof inflateRaw; inflateRawSync: typeof inflateRawSync;
    gzip: typeof gzip; gzipSync: typeof gzipSync;
    gunzip: typeof gunzip; gunzipSync: typeof gunzipSync;
    brotliCompress: typeof brotliCompress; brotliCompressSync: typeof brotliCompressSync;
    brotliDecompress: typeof brotliDecompress; brotliDecompressSync: typeof brotliDecompressSync;
    zstdCompress: typeof zstdCompress; zstdCompressSync: typeof zstdCompressSync;
    zstdDecompress: typeof zstdDecompress; zstdDecompressSync: typeof zstdDecompressSync;
  };
  export default zlib;
}
declare module "buffer" {
  export type Buffer = InstanceType<BufferConstructor>;
  export const Buffer: BufferConstructor;
  export function btoa(data:string): string;
  export function atob(data:string): string;
  export type BufferEncoding =
    | "hex" | "base64" | "base64url" | "utf-8" | "utf8" | "unicode-1-1-utf8" | "unicode-1-1-utf-8"
    | "ucs2" | "ucs-2" | "utf-16le" | "utf16le" | "utf-16" | "utf16" | "utf-16be" | "utf16be"
    | "windows-1252" | "ansi_x3.4-1968" | "ascii" | "cp1252" | "cp819" | "csisolatin1" | "ibm819"
    | "iso-8859-1" | "iso-ir-100" | "iso8859-1" | "iso88591" | "iso_8859-1" | "iso_8859-1:1987"
    | "l1" | "latin1" | "us-ascii" | "x-cp1252";
  export const constants: { MAX_LENGTH: number; MAX_STRING_LENGTH: number };
  const buffer: { Buffer: BufferConstructor; atob:typeof atob; btoa:typeof btoa; constants:typeof constants };
  export default buffer;
}
type NshBlobPart = ArrayBuffer | ArrayBufferView<ArrayBuffer> | Blob | string;
interface BlobPropertyBag { type?: string; endings?: "transparent" | "native" }
interface FilePropertyBag extends BlobPropertyBag { lastModified?: number }
interface Blob {
  stream(): ReadableStream<Uint8Array<ArrayBuffer>>;
  readonly size: number;
  readonly type: string;
  slice(start?: number, end?: number, contentType?: string): Blob;
  arrayBuffer(): Promise<ArrayBuffer>;
  bytes(): Promise<Uint8Array<ArrayBuffer>>;
  text(): Promise<string>;
}
declare var Blob: { prototype: Blob; new(blobParts?: NshBlobPart[], options?: BlobPropertyBag): Blob };
interface File extends Blob {
  readonly name: string;
  readonly lastModified: number;
  readonly webkitRelativePath: string;
}
declare var File: { prototype: File; new(fileBits: NshBlobPart[], fileName: string, options?: FilePropertyBag): File };
interface TextEncoder {
  readonly encoding: string;
  encode(input?: string): Uint8Array<ArrayBuffer>;
  encodeInto(input:string,destination:Uint8Array): {read:number;written:number};
}
declare var TextEncoder: { prototype: TextEncoder; new(): TextEncoder };
interface TextDecoderOptions { fatal?: boolean; ignoreBOM?: boolean }
interface TextDecoder {
  readonly encoding: string;
  readonly fatal: boolean;
  readonly ignoreBOM: boolean;
  decode(input?: ArrayBufferLike | ArrayBufferView, options?: { stream?: boolean }): string;
}
declare var TextDecoder: {
  prototype: TextDecoder;
  new(label?: string, options?: TextDecoderOptions): TextDecoder;
};

declare module "crypto" {
  export type BinaryLike = string | ArrayBuffer | ArrayBufferView;
  export type BinaryToTextEncoding = "base64" | "hex";
  export type CharacterEncoding = "utf8" | "utf-8" | "utf16le" | "utf-16le" | "latin1";
  export type LegacyCharacterEncoding = "ascii";
  export type Encoding = BinaryToTextEncoding | CharacterEncoding | LegacyCharacterEncoding;
  export interface Hash {
    update(data: BinaryLike, encoding?: string): this;
    digest(): Buffer;
    digest(encoding: string): string;
  }
  export type Hmac = Hash;
  export function createHash(algorithm: string): Hash;
  export function createHmac(algorithm: string, key: BinaryLike): Hmac;
  interface DigestConstructor { new(key?: BinaryLike): Hash }
  interface Checksum {
    update(data: BinaryLike): this;
    digest(): number;
  }
  export const Sha1: DigestConstructor, Sha256: DigestConstructor, Sha384: DigestConstructor;
  export const Md5: DigestConstructor, Sha512: DigestConstructor;
  export const Crc32: new() => Checksum, Crc32c: new() => Checksum;
  export type UUID = `${string}-${string}-${string}-${string}-${string}`;
  export function randomUUID(): UUID;
  export function randomBytes(size: number): Buffer;
  export function randomInt(max: number): number;
  export function randomInt(min: number, max: number): number;
  export function randomFillSync<T extends ArrayBufferView>(target: T, offset?: number, size?: number): T;
  type FillCallback<T> = (error: Error | null, buffer: T) => void;
  export function randomFill<T extends ArrayBufferView>(target: T, callback: FillCallback<T>): void;
  export function randomFill<T extends ArrayBufferView>(target: T, size: number, callback: FillCallback<T>): void;
  export function randomFill<T extends ArrayBufferView>(target: T, offset: number, size: number, callback: FillCallback<T>): void;
  export function getRandomValues<T extends ArrayBufferView>(target: T): T;
  export const webcrypto: Crypto;
  export const crypto: {
    readonly subtle: SubtleCrypto;
    createHash: typeof createHash;
    createHmac: typeof createHmac;
    randomUUID: typeof randomUUID;
    randomBytes: typeof randomBytes;
    randomInt: typeof randomInt;
    randomFillSync: typeof randomFillSync;
    randomFill: typeof randomFill;
    getRandomValues: typeof getRandomValues;
  };
  const api: typeof crypto & {
    crypto: typeof crypto;
    webcrypto: typeof webcrypto;
    Md5: typeof Md5; Sha1: typeof Sha1; Sha256: typeof Sha256;
    Sha384: typeof Sha384; Sha512: typeof Sha512;
    Crc32: typeof Crc32; Crc32c: typeof Crc32c;
  };
  export default api;
}
// Merge with lib.dom when present and also support a standalone ES runtime.
interface KeyAlgorithm { name: string }
interface JsonWebKey {
  kty?:string;
  alg?:string;
  ext?:boolean;
  key_ops?:string[];
  k?:string;
  use?:string;
  kid?:string;
}
interface CryptoKey {
  readonly type: "private" | "public" | "secret";
  readonly algorithm: KeyAlgorithm;
  readonly extractable: boolean;
  readonly usages: ("decrypt" | "deriveBits" | "deriveKey" | "encrypt" | "sign" | "unwrapKey" | "verify" | "wrapKey")[];
}
type NshAlgorithm = string | KeyAlgorithm;
type NshHmacParams = { name:string; hash:NshAlgorithm; length?:number };
type NshCryptoSource = ArrayBuffer | ArrayBufferView;
interface SubtleCrypto {
  digest(algorithm:NshAlgorithm, data:NshCryptoSource):Promise<ArrayBuffer>;
  sign(algorithm:NshAlgorithm, key:CryptoKey, data:NshCryptoSource):Promise<ArrayBuffer>;
  verify(algorithm:NshAlgorithm, key:CryptoKey, signature:NshCryptoSource, data:NshCryptoSource):Promise<boolean>;
  importKey(format:"raw"|"raw-secret", data:NshCryptoSource, algorithm:NshHmacParams, extractable:boolean, usages:readonly ("sign"|"verify")[]):Promise<CryptoKey>;
  importKey(format:"jwk", data:JsonWebKey, algorithm:NshHmacParams, extractable:boolean, usages:readonly ("sign"|"verify")[]):Promise<CryptoKey>;
  generateKey(algorithm:NshHmacParams, extractable:boolean, usages:("sign"|"verify")[]):Promise<CryptoKey>;
  exportKey(format:"raw"|"raw-secret", key:CryptoKey):Promise<ArrayBuffer>;
  exportKey(format:"jwk", key:CryptoKey):Promise<JsonWebKey>;
}
declare var CryptoKey: typeof globalThis extends {onmessage:any; CryptoKey:infer T} ? T : {prototype:CryptoKey; new(token:never):CryptoKey};
declare var Crypto: typeof globalThis extends {onmessage:any; Crypto:infer T} ? T : {prototype:Crypto; new(token:never):Crypto};
declare var SubtleCrypto: typeof globalThis extends {onmessage:any; SubtleCrypto:infer T} ? T : {prototype:SubtleCrypto; new(token:never):SubtleCrypto};
interface Crypto {
  readonly subtle: SubtleCrypto;
  createHash: typeof import("crypto").createHash;
  createHmac: typeof import("crypto").createHmac;
  randomBytes: typeof import("crypto").randomBytes;
  randomInt: typeof import("crypto").randomInt;
  randomFillSync: typeof import("crypto").randomFillSync;
  randomFill: typeof import("crypto").randomFill;
  randomUUID(): import("crypto").UUID;
  getRandomValues<T extends ArrayBufferView>(target: T): T;
}
declare var crypto: Crypto;

declare module "nsh/extensions" {
  export interface ExtensionInfo {
    readonly id: string;
    readonly version: string;
    readonly build: number;
    readonly api: string;
    readonly state: "running" | "trial" | "incompatible" | "failed";
  }
  export interface ExtensionActivation {
    readonly id: string;
    readonly ok: boolean;
    readonly error?: unknown;
  }
  export interface ExtensionsModule {
    list(): ExtensionInfo[];
    activate(api: unknown): Promise<ExtensionActivation[]>;
  }
  export const Extensions: ExtensionsModule;
}

declare module "nsh/updater" {
  export interface UpdateProgress { received: number; total?: number }
  export interface UpdateCheckOptions { url?: string; channel?: string; locale?: string }
  export interface DownloadUpdateOptions { signal?: AbortSignal }
  export interface UpdatePromptOptions { channel?: string; locale?: string; quiet?: boolean }
  export interface PackageCheckOptions { locale?: string; url?: string }
  export interface ExtensionCheckOptions { locale?: string; url?: string }
  export interface AppUpdate {
    version: string; notes?: string; url: string; canInstall: boolean; shell: boolean;
  }
  export interface RunningPackage { version: string; build: number }
  export interface PackageUpdate extends RunningPackage { notes?: string; size?: number }
  export interface ExtensionUpdate extends PackageUpdate { id: string }
  export type InstalledExtension = import("nsh/extensions").ExtensionInfo;
  export interface ShellInfo { version?: string; build?: number; nshVersion: string; packages: boolean }
  export function shellInfo(): ShellInfo;
  export function checkForUpdate(options?: UpdateCheckOptions): Promise<AppUpdate | null>;
  export function promptForUpdate(options?: UpdatePromptOptions): Promise<void>;
  export function downloadUpdate(onProgress?: (progress: UpdateProgress) => void, options?: DownloadUpdateOptions): Promise<void>;
  export function installAndRestart(): Promise<void>;
  export function installOnQuit(): Promise<void>;
  export function checkForPackage(options?: PackageCheckOptions): Promise<PackageUpdate | null>;
  export function downloadPackage(onProgress?: (progress: UpdateProgress) => void): Promise<void>;
  export function restartToPackage(): Promise<void>;
  export function runningPackage(): RunningPackage | null;
  export function installedExtensions(): InstalledExtension[];
  export function checkForExtension(id: string, options?: ExtensionCheckOptions): Promise<ExtensionUpdate | null>;
  export function downloadExtension(available: ExtensionUpdate, onProgress?: (progress: UpdateProgress) => void): Promise<void>;
}

declare module "nsh/i18n" {
  export interface Translations {}
  export interface TranslationLocales {}
  export type TranslationKey = keyof Translations extends never ? string : keyof Translations;
  export type LocaleTag = keyof TranslationLocales extends never ? string : keyof TranslationLocales | (string & {});
  export function t<K extends TranslationKey>(key: K, ...args: K extends keyof Translations
    ? keyof Translations[K] extends never ? [options?: { locale?: LocaleTag }]
                                         : [options: Translations[K] & { locale?: LocaleTag }]
    : [options?: { locale?: string; [name: string]: unknown }]): string;
  export function setLocale(locale: LocaleTag | null): void;
  export function availableLocales(): string[];
  export function addTranslations(translations: Record<string, Record<string, string>>): void;
}
