// Generated with zig build types from src/js/api.zig and src/js/types.d.ts.in.
declare module "nsh" {
  export type Dim = number | "auto" | `${number}%`;
  export type Color = string | number;

  export interface StateStyle {
    backgroundColor?: Color;
    borderColor?: Color;
    borderWidth?: number;
    borderRadius?: number;
    opacity?: number;
    transitionMs?: number;
  }

  export interface Style {
    display?: "flex" | "block" | "none";
    flexDirection?: "row" | "column";
    justifyContent?: "flex-start" | "flex-end" | "center" | "space-between" | "space-around" | "space-evenly";
    alignItems?: "auto" | "flex-start" | "flex-end" | "center" | "stretch";
    flexGrow?: number;
    flexShrink?: number;
    width?: Dim;
    height?: Dim;
    padding?: number;
    paddingHorizontal?: number;
    paddingVertical?: number;
    paddingTop?: number;
    paddingRight?: number;
    paddingBottom?: number;
    paddingLeft?: number;
    margin?: number;
    marginTop?: number;
    marginRight?: number;
    marginBottom?: number;
    marginLeft?: number;
    gap?: number;
    rowGap?: number;
    columnGap?: number;
    backgroundColor?: Color;
    borderColor?: Color;
    borderWidth?: number;
    borderRadius?: number;
    opacity?: number;
    transitionMs?: number;
    color?: Color;
    fontSize?: number;
    fontWeight?: "normal" | "bold" | "600" | "700";
    hoverBg?: Color;
    activeBg?: Color;
    hoverStyle?: StateStyle;
    activeStyle?: StateStyle;
    focusStyle?: StateStyle;
    disabledStyle?: StateStyle;
  }

  export interface Signal<T> {
    (): T;
    get(): T;
    peek(): T;
    set(next: T): void;
    update(fn: (prev: T) => T): void;
  }

  export type Accessor<T> = () => T;
  export interface Context<T> extends Accessor<T> {
    Provider(props: { value: T; children?: JSX.Element }): JSX.Element;
  }

  export type NodeId = number;
  export interface NodeRef {
    readonly id: NodeId;
  }
  export type Ref = Signal<NodeRef | null> | ((node: NodeRef | null) => void);
  export type Component<P = {}> = (props: P) => JSX.Element;
  export type ViewStyle = Style;
  export type TextStyle = Style;

  export interface CommonProps {
    /** Stable selector for headless UI tests. */
    testID?: string;
    ref?: Ref;
    class?: string;
    className?: string;
    style?: Style;
    hoverStyle?: StateStyle;
    activeStyle?: StateStyle;
    focusStyle?: StateStyle;
    disabledStyle?: StateStyle;
    disabled?: boolean;
    onPress?: () => void;
  }

  export interface ViewProps extends CommonProps {
    children?: JSX.Element;
  }
  export interface TextProps extends CommonProps {
    children?: string | number | readonly (string | number)[];
  }
  export interface InputProps extends CommonProps {
    value?: string;
    placeholder?: string;
    maxLength?: number;
    onChange?: (value: string) => void;
    onInputChange?: (value: string) => void;
  }
  export interface ScrollProps extends ViewProps {
    onScroll?: (offsetY: number, viewportHeight: number) => void;
  }
  export interface ImageProps extends CommonProps {
    src: string;
    fit?: "contain" | "cover" | "fill";
  }
  export interface OverlayProps extends ViewProps {}
  export interface IfProps {
    when: boolean;
    else?: JSX.Element;
    children?: JSX.Element;
  }
  export interface EachProps<T> {
    of: readonly T[];
    key?: (item: T, index: number) => string | number;
    children: (item: T, index: number) => JSX.Element;
  }
  export interface ListProps<T> extends CommonProps {
    of: readonly T[];
    itemHeight: number;
    overscan?: number;
    onScroll?: (offsetY: number, viewportHeight: number) => void;
    /** Accessors follow the current item when a native row is recycled. */
    children: (item: Accessor<T>, index: Accessor<number>) => JSX.Element;
  }

  export namespace JSX {
    type Element = NodeId | boolean | null | undefined | readonly Element[];
    interface ElementChildrenAttribute { children: {}; }
    interface IntrinsicElements {}
  }

  export function split<T extends object, K extends readonly (keyof T)[]>(props: T, keys: K): [Pick<T, K[number]>, Omit<T, K[number]>];
  export function signal<T>(initial: T): Signal<T>;
  export function effect(fn: () => void): void;
  export function computed<T>(fn: (previous: T | undefined) => T): Accessor<T>;
  export function context<T>(defaultValue: T): Context<T>;
  export function cleanup(fn: () => void): void;
  export function onCleanup(fn: () => void): void;
  export function untracked<T>(fn: () => T): T;
  export function batch<T>(fn: () => T): T;
  export function mount(root: () => JSX.Element): void;
  export function View(props: ViewProps): JSX.Element;
  export function Text(props: TextProps): JSX.Element;
  export function Input(props: InputProps): JSX.Element;
  export function Scroll(props: ScrollProps): JSX.Element;
  export function Image(props: ImageProps): JSX.Element;
  export function Overlay(props: OverlayProps): JSX.Element;
  export function If(props: IfProps): JSX.Element;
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
  export function setStyle(id: NodeId, style: Style): void;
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
