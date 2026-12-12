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

  export function split<T extends object, K extends readonly (keyof T)[]>(props: T, keys: K): [Pick<T, K[number]>, Omit<T, K[number]>];
  export function signal<T>(initial: T): Signal<T>;
  export function effect(fn: () => void): void;
  export type Accessor<T> = () => T;
  export interface Context<T> extends Accessor<T> {
    Provider(props: { value: T; children?: JSX.Element }): JSX.Element;
  }
  export function context<T>(defaultValue: T): Context<T>;
  export function computed<T>(fn: (previous: T | undefined) => T): Accessor<T>;
  export function cleanup(fn: () => void): void;
  export { cleanup as onCleanup };
  export function untracked<T>(fn: () => T): T;
  export function batch<T>(fn: () => T): T;
  export function mount(root: () => JSX.Element): void;

  export interface NodeRef {
    readonly id: number;
  }
  export type Ref = Signal<NodeRef | null> | ((node: NodeRef | null) => void);
  export interface ViewProps {
    ref?: Ref;
    class?: string;
    style?: Style;
    hoverStyle?: StateStyle;
    activeStyle?: StateStyle;
    focusStyle?: StateStyle;
    disabledStyle?: StateStyle;
    disabled?: boolean;
    onPress?: () => void;
    children?: JSX.Element | JSX.Element[] | null;
  }

  export interface TextProps {
    ref?: Ref;
    class?: string;
    style?: Style;
    children?: string | number | Array<string | number>;
  }

  export interface InputProps {
    ref?: Ref;
    class?: string;
    style?: Style;
    focusStyle?: StateStyle;
    disabledStyle?: StateStyle;
    disabled?: boolean;
    value?: string;
    placeholder?: string;
    maxLength?: number;
    onChange?: (value: string) => void;
  }

  export interface IfProps {
    when: boolean;
    else?: JSX.Element;
    children?: JSX.Element;
  }

  export interface ScrollProps {
    ref?: Ref;
    class?: string;
    style?: Style;
    onScroll?: (offsetY: number, viewportHeight: number) => void;
    children?: JSX.Element | JSX.Element[] | null;
  }

  export interface ImageProps {
    ref?: Ref;
    class?: string;
    style?: Style;
    src: string;
    fit?: "contain" | "cover" | "fill";
  }

  export interface OverlayProps {
    ref?: Ref;
    class?: string;
    style?: Style;
    children?: JSX.Element | JSX.Element[] | null;
  }

  export interface EachProps<T> {
    of: T[];
    key?: (item: T, index: number) => string | number;
    children: (item: T, index: number) => JSX.Element;
  }

  export interface ListProps<T> {
    ref?: Ref;
    class?: string;
    style?: Style;
    of: T[];
    itemHeight: number;
    overscan?: number;
    /** Accessors follow the current item when a native row is recycled. */
    children: (item: () => T, index: () => number) => JSX.Element;
  }

  export function View(props: ViewProps): JSX.Element;
  export function Text(props: TextProps): JSX.Element;
  export function Input(props: InputProps): JSX.Element;
  export function Scroll(props: ScrollProps): JSX.Element;
  export function Image(props: ImageProps): JSX.Element;
  export function Overlay(props: OverlayProps): JSX.Element;
  export function If(props: IfProps): JSX.Element;
  export function Each<T>(props: EachProps<T>): JSX.Element;
  export function List<T>(props: ListProps<T>): JSX.Element;
}

declare namespace JSX {
  type Element = number | null | undefined | Element[];
  interface ElementChildrenAttribute {
    children: {};
  }
}
