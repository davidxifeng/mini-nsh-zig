import { signal, mount, View, Text, Image, List, Overlay, If } from "nsh";

const ITEMS = Array.from({ length: 10000 }, (_, i) => ({
  id: i + 1,
  title: `Virtualized Row #${i + 1}`,
  subtitle: i % 2 === 0 ? "SF Symbol + Native Taffy + CoreText" : "O(viewport) mounted nodes • Zero VDOM",
  icon: i % 3 === 0 ? "sf:sparkles" : i % 3 === 1 ? "sf:bolt.fill" : "sf:star.fill",
}));

function ShowcaseApp() {
  const dark = signal(false);
  const modalOpen = signal(false);
  const selected = signal(ITEMS[0]);

  const bgPage = () => (dark() ? "#0F172A" : "#F8FAFC");
  const bgCard = () => (dark() ? "#1E293B" : "#FFFFFF");
  const borderCard = () => (dark() ? "#334155" : "#E2E8F0");
  const textPrimary = () => (dark() ? "#F8FAFC" : "#0F172A");
  const textMuted = () => (dark() ? "#94A3B8" : "#64748B");

  return (
    <View
      class="flex-1 p-6 gap-4 transition duration-200"
      style={{ backgroundColor: bgPage() }}
    >
      <View class="flex-row items-center justify-between gap-2">
        <View class="flex-row items-center gap-3 flex-1">
          <View
            class="w-10 h-10 rounded-xl items-center justify-center border"
            style={{ backgroundColor: bgCard(), borderColor: borderCard() }}
          >
            <Image class="w-5 h-5" src="sf:sparkles" fit="contain" />
          </View>
          <View class="gap-1 flex-1">
            <Text class="text-xl font-bold" style={{ color: textPrimary() }}>
              Mini NSH Showcase
            </Text>
            <Text class="text-xs" style={{ color: textMuted() }}>
              10k Virtualized List • SF Symbols • Overlay
            </Text>
          </View>
        </View>

        <View class="flex-row items-center gap-2">
          <View
            class="px-3 py-2 rounded-lg bg-blue-600 hover:bg-blue-700 active:bg-blue-800 transition duration-150"
            onPress={() => modalOpen.set(true)}
          >
            <Text class="text-xs font-semibold text-white">Open Overlay</Text>
          </View>

          <View
            class="px-3 py-2 rounded-lg border transition duration-150"
            style={{
              backgroundColor: dark() ? "#334155" : "#E2E8F0",
              borderColor: borderCard(),
            }}
            onPress={() => dark.set(!dark())}
          >
            <Text class="text-xs font-semibold" style={{ color: textPrimary() }}>
              {dark() ? "Light" : "Dark"}
            </Text>
          </View>
        </View>
      </View>

      <List
        class="flex-1 rounded-xl border p-2"
        style={{ backgroundColor: bgCard(), borderColor: borderCard() }}
        of={ITEMS}
        itemHeight={54}
        overscan={4}
      >
        {(item) => (
          <View
            class="h-12 px-3 rounded-lg flex-row items-center justify-between border transition duration-150"
            style={{
              backgroundColor: dark() ? "#0F172A" : "#F8FAFC",
              borderColor: borderCard(),
              marginBottom: 6,
            }}
            hoverStyle={{ borderColor: "#3B82F6" }}
            onPress={() => {
              selected.set(item());
              modalOpen.set(true);
            }}
          >
            <View class="flex-row items-center gap-3 flex-1">
              <Image class="w-5 h-5" src={item().icon} fit="contain" />
              <View class="gap-1 flex-1">
                <Text class="text-sm font-semibold" style={{ color: textPrimary() }}>
                  {item().title}
                </Text>
                <Text class="text-xs" style={{ color: textMuted() }}>
                  {item().subtitle}
                </Text>
              </View>
            </View>
            <Text class="text-xs font-semibold text-blue-600">Inspect</Text>
          </View>
        )}
      </List>

      <If when={modalOpen()}>
        <Overlay
          class="w-full h-full items-center justify-center p-6"
          style={{ backgroundColor: "#00000080" }}
        >
          <View
            class="w-80 p-6 rounded-2xl border gap-4"
            style={{ backgroundColor: bgCard(), borderColor: borderCard() }}
          >
            <View class="flex-row items-center gap-3">
              <Image class="w-6 h-6" src={selected().icon} fit="contain" />
              <Text class="text-lg font-bold" style={{ color: textPrimary() }}>
                {selected().title}
              </Text>
            </View>
            <Text class="text-sm" style={{ color: textMuted() }}>
              {selected().subtitle}
            </Text>
            <View
              class="h-10 rounded-lg items-center justify-center bg-blue-600 hover:bg-blue-700 active:bg-blue-800"
              onPress={() => modalOpen.set(false)}
            >
              <Text class="text-sm font-semibold text-white">Close Overlay</Text>
            </View>
          </View>
        </Overlay>
      </If>
    </View>
  );
}

mount(() => <ShowcaseApp />);
