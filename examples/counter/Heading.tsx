import { Text, View } from "nsh";
import type { Theme } from "./theme";

export function Heading(props: { theme: Theme }) {
  return (
    <View style={{ flexDirection: "column", gap: 4 }}>
      <Text style={{ fontSize: 20, fontWeight: "bold", color: props.theme.text }}>
        NSH in Zig
      </Text>
      <Text style={{ fontSize: 12, color: props.theme.muted }}>
        TSX components • Native state styles
      </Text>
    </View>
  );
}
