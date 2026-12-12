import { batch, Input, If, mount, signal, Text, View } from "nsh";
import { DARK, LIGHT, CurrentTheme } from "./counter/theme";
import { Heading } from "./counter/Heading";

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
        <CurrentTheme.Provider value={theme()}>
          <Heading />
        </CurrentTheme.Provider>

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
