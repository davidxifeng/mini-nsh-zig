import { signal, computed, mount, View, Text, Input, Scroll, If, Each } from "nsh";
import type { Signal } from "nsh";

interface Task {
  id: number;
  title: string;
  done: Signal<boolean>;
}

function TasksApp() {
  const dark = signal(false);
  const draft = signal("");
  const nextId = signal(7);
  const tasks = signal<Task[]>([
    { id: 1, title: "Build native Zig Taffy layout engine", done: signal(true) },
    { id: 2, title: "Embed QuickJS-NG with zero Node.js", done: signal(true) },
    { id: 3, title: "Lower Tailwind classes in Zig Core", done: signal(true) },
    { id: 4, title: "Implement native scroll container", done: signal(false) },
    { id: 5, title: "Add keyed Each list reconciliation", done: signal(false) },
    { id: 6, title: "Verify Tasks.tsx on macOS Retina display", done: signal(false) },
  ]);

  const bgPage = () => (dark() ? "#0F172A" : "#F8FAFC");
  const bgCard = () => (dark() ? "#1E293B" : "#FFFFFF");
  const borderCard = () => (dark() ? "#334155" : "#E2E8F0");
  const textPrimary = () => (dark() ? "#F8FAFC" : "#0F172A");
  const textMuted = () => (dark() ? "#94A3B8" : "#64748B");

  function addTask() {
    const title = draft().trim();
    if (title.length === 0) return;
    const id = nextId();
    nextId.set(id + 1);
    tasks.update((list) => [{ id, title, done: signal(false) }, ...list]);
    draft.set("");
  }

  function toggleTask(task: Task) {
    task.done.set(!task.done());
  }

  function removeTask(id: number) {
    tasks.update((list) => list.filter((t) => t.id !== id));
  }

  const remaining = computed(() => tasks().filter((t) => !t.done()).length);

  return (
    <View
      class="flex-1 p-6 gap-4"
      style={{ backgroundColor: bgPage() }}
    >
      <View class="flex-row items-center justify-between">
        <View class="gap-1">
          <Text class="text-xl font-bold" style={{ color: textPrimary() }}>
            Mini NSH Tasks
          </Text>
          <Text class="text-xs" style={{ color: textMuted() }}>
            Native Scroll + Keyed Each + Tailwind in Zig
          </Text>
        </View>

        <View
          class="px-3 py-2 rounded-lg border border-[#CBD5E1] bg-slate-200 hover:bg-slate-300 active:bg-slate-400"
          style={{
            backgroundColor: dark() ? "#334155" : "#E2E8F0",
            borderColor: borderCard(),
          }}
          onPress={() => dark.set(!dark())}
        >
          <Text class="text-xs font-semibold" style={{ color: textPrimary() }}>
            {dark() ? "Light Mode" : "Dark Mode"}
          </Text>
        </View>
      </View>

      <View class="flex-row items-center gap-3">
        <Input
          class="flex-1 h-10 px-3 rounded-lg border"
          style={{
            backgroundColor: bgCard(),
            borderColor: borderCard(),
            color: textPrimary(),
            fontSize: 14,
          }}
          focusStyle={{ borderColor: "#2563EB", borderWidth: 2 }}
          placeholder="Add a new native task..."
          value={draft()}
          onChange={(v) => draft.set(v)}
        />

        <View
          class="h-10 px-4 rounded-lg items-center justify-center bg-blue-600 hover:bg-blue-700 active:bg-blue-800 disabled:opacity-40"
          disabled={draft().trim().length === 0}
          onPress={addTask}
        >
          <Text class="text-sm font-semibold text-white">Add Task</Text>
        </View>
      </View>

      <Scroll
        class="flex-1 rounded-xl border p-3"
        style={{ backgroundColor: bgCard(), borderColor: borderCard() }}
      >
        <View class="gap-2">
          <Each of={tasks()} key={(t) => t.id}>
            {(task) => (
              <View
                class="flex-row items-center justify-between p-3 rounded-lg border"
                style={{
                  backgroundColor: dark() ? "#0F172A" : "#F8FAFC",
                  borderColor: borderCard(),
                }}
              >
                <View
                  class="flex-row items-center gap-3 flex-1"
                  onPress={() => toggleTask(task)}
                >
                  <View
                    class="w-6 h-6 rounded-md items-center justify-center border"
                    style={{
                      backgroundColor: task.done() ? "#16A34A" : bgCard(),
                      borderColor: task.done() ? "#16A34A" : "#94A3B8",
                    }}
                  >
                    <Text class="text-xs font-bold text-white">
                      {task.done() ? "✓" : ""}
                    </Text>
                  </View>

                  <Text
                    class="text-sm flex-1"
                    style={{
                      color: task.done() ? textMuted() : textPrimary(),
                    }}
                  >
                    {task.title}
                  </Text>
                </View>

                <View
                  class="px-2 py-1 rounded-md bg-red-500 hover:bg-red-600 active:bg-red-700"
                  onPress={() => removeTask(task.id)}
                >
                  <Text class="text-xs font-semibold text-white">Delete</Text>
                </View>
              </View>
            )}
          </Each>

          <If when={tasks().length === 0}>
            <View class="p-6 items-center justify-center">
              <Text class="text-sm" style={{ color: textMuted() }}>
                All tasks completed! Add one above.
              </Text>
            </View>
          </If>
        </View>
      </Scroll>

      <View class="flex-row items-center justify-between">
        <Text class="text-xs" style={{ color: textMuted() }}>
          {remaining()} remaining · {tasks().length} total
        </Text>
        <Text class="text-xs" style={{ color: textMuted() }}>
          Scrollable native NSScrollView
        </Text>
      </View>
    </View>
  );
}

mount(() => <TasksApp />);
