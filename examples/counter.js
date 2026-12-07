import {
  ROOT_ID,
  signal,
  effect,
  createView,
  createText,
  createInput,
  insert,
  setStyle,
  setText,
  setInputValue,
  onPress,
  onInputChange,
} from "nsh";

const count = signal(0);
const dark = signal(false);
const name = signal("QuickJS");

const lightTheme = {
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
};

const darkTheme = {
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
};

function theme() {
  return dark() ? darkTheme : lightTheme;
}

effect(() => {
  setStyle(ROOT_ID, {
    flexDirection: "column",
    padding: 24,
    gap: 16,
    backgroundColor: theme().bg,
  });
});

// Header
const header = createView();
insert(ROOT_ID, header);
setStyle(header, {
  flexDirection: "row",
  justifyContent: "space-between",
  alignItems: "center",
});

const titleCol = createView();
insert(header, titleCol);
setStyle(titleCol, { flexDirection: "column", gap: 4 });

const title = createText("Mini NSH (QuickJS-NG + Zig)");
insert(titleCol, title);

const subtitle = createText("ES Module 'nsh' -> Zig Reactive Graph -> Taffy + CoreText");
insert(titleCol, subtitle);

effect(() => {
  setStyle(title, { fontSize: 20, fontWeight: "bold", color: theme().text });
  setStyle(subtitle, { fontSize: 12, color: theme().muted });
});

// Theme toggle button
const toggleBtn = createView();
insert(header, toggleBtn);
const toggleLabel = createText("Dark Mode");
insert(toggleBtn, toggleLabel);
onPress(toggleBtn, () => dark.update((d) => !d));

effect(() => {
  setStyle(toggleBtn, {
    paddingHorizontal: 12,
    paddingVertical: 8,
    borderRadius: 8,
    backgroundColor: dark() ? theme().accent : theme().secondary,
    hoverBg: dark() ? theme().accentHover : theme().secondaryHover,
  });
  setStyle(toggleLabel, {
    fontSize: 12,
    fontWeight: "bold",
    color: dark() ? "#FFFFFF" : theme().text,
  });
  setText(toggleLabel, dark() ? "Light Mode" : "Dark Mode");
});

// Counter card
const card = createView();
insert(ROOT_ID, card);
const countText = createText("Count: 0");
insert(card, countText);

const btnRow = createView();
insert(card, btnRow);
setStyle(btnRow, { flexDirection: "row", gap: 10 });

const decBtn = createView();
insert(btnRow, decBtn);
const decLbl = createText("Decrement (-1)");
insert(decBtn, decLbl);
onPress(decBtn, () => count.update((c) => c - 1));

const incBtn = createView();
insert(btnRow, incBtn);
const incLbl = createText("Increment (+1)");
insert(incBtn, incLbl);
onPress(incBtn, () => count.update((c) => c + 1));

effect(() => {
  setStyle(card, {
    flexDirection: "column",
    padding: 18,
    gap: 12,
    borderRadius: 12,
    borderWidth: 1,
    borderColor: theme().border,
    backgroundColor: theme().cardBg,
  });
  setText(countText, "Count: " + count());
  setStyle(countText, { fontSize: 18, fontWeight: "bold", color: theme().text });
  setStyle(decBtn, {
    paddingHorizontal: 14,
    paddingVertical: 9,
    borderRadius: 8,
    backgroundColor: theme().secondary,
    hoverBg: theme().secondaryHover,
    activeBg: theme().secondaryActive,
  });
  setStyle(decLbl, { fontSize: 13, fontWeight: "bold", color: theme().text });
  setStyle(incBtn, {
    paddingHorizontal: 14,
    paddingVertical: 9,
    borderRadius: 8,
    backgroundColor: theme().accent,
    hoverBg: theme().accentHover,
    activeBg: theme().accentActive,
  });
  setStyle(incLbl, { fontSize: 13, fontWeight: "bold", color: "#FFFFFF" });
});

// Native Input card
const inputCard = createView();
insert(ROOT_ID, inputCard);
const greeting = createText("Hello, QuickJS!");
insert(inputCard, greeting);
const input = createInput("Type your name...");
insert(inputCard, input);
setInputValue(input, "QuickJS");
onInputChange(input, (val) => name.set(val));

effect(() => {
  setStyle(inputCard, {
    flexDirection: "column",
    padding: 18,
    gap: 10,
    borderRadius: 12,
    borderWidth: 1,
    borderColor: theme().border,
    backgroundColor: theme().cardBg,
  });
  setText(greeting, "Hello, " + (name() || "stranger") + "!");
  setStyle(greeting, { fontSize: 15, fontWeight: "bold", color: theme().text });
  setStyle(input, {
    height: 38,
    borderRadius: 8,
    borderWidth: 1,
    borderColor: theme().border,
    backgroundColor: theme().inputBg,
    color: theme().text,
  });
});
