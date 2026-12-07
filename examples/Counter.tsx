import { batch, Input, If, mount, signal, Text, View } from "nsh";

interface Theme {
  bg: string;
  cardBg: string;
  border: string;
  text: string;
  muted: string;
  accent: string;
  accentHover: string;
  accentActive: string;
  secondary: string;
  secondaryHover: string;
  secondaryActive: string;
  inputBg: string;
  bannerBg: string;
  bannerBorder: string;
  bannerText: string;
}

const LIGHT: Theme = {
  bg: "#F8FAFC",
  cardBg: "#FFFFFF",
  border: "#E2E8F0",
  text: "#0F172A",
  muted: "#64748B",
  accent: "#2563EB",
  accentHover: "#1D4ED8",
  accentActive: "#1E40AF",
  secondary: "#F1F5F9",
  secondaryHover: "#E2E8F0",
  secondaryActive: "#CBD5E1",
  inputBg: "#F8FAFC",
  bannerBg: "#ECFDF5",
  bannerBorder: "#6EE7B7",
  bannerText: "#065F46",
};

const DARK: Theme = {
  bg: "#0B1120",
  cardBg: "#111827",
  border: "#1F2937",
  text: "#F8FAFC",
  muted: "#94A3B8",
  accent: "#3B82F6",
  accentHover: "#2563EB",
  accentActive: "#1D4ED8",
  secondary: "#1F2937",
  secondaryHover: "#374151",
  secondaryActive: "#4B5563",
  inputBg: "#0F172A",
  bannerBg: "#064E3B",
  bannerBorder: "#10B981",
  bannerText: "#D1FAE5",
};

function App() {
  const count = signal<number>(0);
  const dark = signal<boolean>(false);
  const name = signal<string>("TSX");
  const theme = () => (dark() ? DARK : LIGHT);

  return (
    <View
      style={{
        flexDirection: "column",
        padding: 24,
        gap: 16,
        flexGrow: 1,
        backgroundColor: theme().bg,
      }}
    >
      <View
        style={{
          flexDirection: "row",
          justifyContent: "space-between",
          alignItems: "center",
        }}
      >
        <View style={{ flexDirection: "column", gap: 4 }}>
          <Text style={{ fontSize: 20, fontWeight: "bold", color: theme().text }}>
            Mini NSH (TSX + QuickJS + Zig)
          </Text>
          <Text style={{ fontSize: 12, color: theme().muted }}>
            Compiled in Zig to nsh:rt • Zero Node.js • Native State Styles
          </Text>
        </View>

        <View
          style={{
            paddingHorizontal: 12,
            paddingVertical: 8,
            borderRadius: 8,
            backgroundColor: dark() ? theme().accent : theme().secondary,
          }}
          hoverStyle={{
            backgroundColor: dark() ? theme().accentHover : theme().secondaryHover,
          }}
          activeStyle={{
            backgroundColor: dark() ? theme().accentActive : theme().secondaryActive,
          }}
          onPress={() => dark.update((d) => !d)}
        >
          <Text
            style={{
              fontSize: 12,
              fontWeight: "bold",
              color: dark() ? "#FFFFFF" : theme().text,
            }}
          >
            {dark() ? "Light Mode" : "Dark Mode"}
          </Text>
        </View>
      </View>

      <View
        style={{
          flexDirection: "column",
          padding: 18,
          gap: 12,
          borderRadius: 12,
          borderWidth: 1,
          borderColor: theme().border,
          backgroundColor: theme().cardBg,
        }}
      >
        <Text style={{ fontSize: 18, fontWeight: "bold", color: theme().text }}>
          Count: {count()}
        </Text>

        <View style={{ flexDirection: "row", gap: 10 }}>
          <View
            style={{
              paddingHorizontal: 14,
              paddingVertical: 9,
              borderRadius: 8,
              backgroundColor: theme().secondary,
            }}
            hoverStyle={{ backgroundColor: theme().secondaryHover }}
            activeStyle={{ backgroundColor: theme().secondaryActive }}
            disabledStyle={{ opacity: 0.4 }}
            disabled={count() <= 0}
            onPress={() => count.update((c) => c - 1)}
          >
            <Text style={{ fontSize: 13, fontWeight: "bold", color: theme().text }}>
              Decrement (-1)
            </Text>
          </View>

          <View
            style={{
              paddingHorizontal: 14,
              paddingVertical: 9,
              borderRadius: 8,
              backgroundColor: theme().accent,
            }}
            hoverStyle={{ backgroundColor: theme().accentHover }}
            activeStyle={{ backgroundColor: theme().accentActive }}
            onPress={() => count.update((c) => c + 1)}
          >
            <Text style={{ fontSize: 13, fontWeight: "bold", color: "#FFFFFF" }}>
              Increment (+1)
            </Text>
          </View>

          <View
            style={{
              paddingHorizontal: 14,
              paddingVertical: 9,
              borderRadius: 8,
              backgroundColor: theme().secondary,
            }}
            hoverStyle={{ backgroundColor: theme().secondaryHover }}
            onPress={() =>
              batch(() => {
                count.set(0);
                name.set("TSX");
              })
            }
          >
            <Text style={{ fontSize: 13, fontWeight: "bold", color: theme().text }}>
              Reset
            </Text>
          </View>
        </View>
      </View>

      <If when={count() >= 3}>
        <View
          style={{
            padding: 14,
            borderRadius: 10,
            borderWidth: 1,
            borderColor: theme().bannerBorder,
            backgroundColor: theme().bannerBg,
          }}
        >
          <Text style={{ fontSize: 13, fontWeight: "bold", color: theme().bannerText }}>
            Milestone reached (count &gt;= 3)! Mounted by nsh:rt cond().
          </Text>
        </View>
      </If>

      <View
        style={{
          flexDirection: "column",
          padding: 18,
          gap: 10,
          borderRadius: 12,
          borderWidth: 1,
          borderColor: theme().border,
          backgroundColor: theme().cardBg,
        }}
      >
        <Text style={{ fontSize: 15, fontWeight: "bold", color: theme().text }}>
          Hello, {name() || "stranger"}! (maxLength=20, native focusStyle)
        </Text>
        <Input
          style={{
            height: 38,
            borderRadius: 8,
            borderWidth: 1,
            borderColor: theme().border,
            backgroundColor: theme().inputBg,
            color: theme().text,
          }}
          focusStyle={{
            borderColor: theme().accent,
            borderWidth: 2,
          }}
          placeholder="Type your name..."
          value={name()}
          maxLength={20}
          onChange={(v: string) => name.set(v)}
        />
      </View>
    </View>
  );
}

mount(() => <App />);
