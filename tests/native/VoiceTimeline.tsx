import { batch, mount, Text, View } from "nsh";
import { VoiceDiagnostics } from "./src/components/VoiceDiagnostics";
import { setVoiceFullDuplexEnabled, voiceFullDuplexEnabled, voicePipelineTrace } from "./src/store/voiceAssistant";

// Switching pipeline preferences emits real SYS events without starting a session.
function append(count: number) {
  batch(() => {
    for (let i = 0; i < count; i++) setVoiceFullDuplexEnabled(!voiceFullDuplexEnabled());
  });
}

append(24);
mount(() => <View>
  <VoiceDiagnostics onEditPrompt={() => {}}/>
  <Text>Events {voicePipelineTrace().length}</Text>
  <View testID="append-events" onPress={() => append(8)}><Text>Append</Text></View>
</View>);
