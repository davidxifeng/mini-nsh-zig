import { Text, View } from "nsh";
import { CurrentTheme } from "./theme";

export function Heading() {
  return (
    <View style={{ flexDirection: "column", gap: 4 }}>
      <Text style={{ fontSize: 20, fontWeight: "bold", color: CurrentTheme().text }}>
        NSH in Zig
      </Text>
      <Text style={{ fontSize: 12, color: CurrentTheme().muted }}>
        TSX components • Native state styles
      </Text>
    </View>
  );
}
