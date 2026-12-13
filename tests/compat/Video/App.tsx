import { If, mount, signal, Text, View, Video, type VideoRef } from "nsh";
import silent from "./silent.mp4";

const source = signal(silent), active = signal(true), expand = signal(false);
const result = signal("waiting");
let player!: VideoRef;
let removed: VideoRef | undefined;

mount(() => <View>
  <If when={active()}>
    <Video ref={player} testID="video" src={source()} class="object-fill"
      poster="https://media.example.com/poster.png" controls={expand()}
      style={{width:120,height:80,objectFit:expand() ? "cover" : undefined}}
      paused={!expand()} audioSession="playback"
      onLoadStart={() => result.set("starting")} onError={e => result.set(e.code ?? e.message)}/>
  </If>
  <Text>{result()}</Text>
  <Text testID="controls" onPress={() => expand.set(!expand())}>Controls</Text>
  <Text testID="seek" onPress={() => player.seek(.5)}>Seek</Text>
  <Text testID="other" onPress={() => source.set("https://media.example.com/file.mp4")}>Other</Text>
  <Text testID="deny" onPress={() => source.set("https://other.example.com/file.mp4")}>Deny</Text>
  <Text testID="local" onPress={() => source.set(silent)}>Local</Text>
  <Text testID="toggle" onPress={() => { if (active()) removed = player; active.set(!active()); }}>Toggle</Text>
  <Text testID="old" onPress={() => removed?.seek(1)}>Old</Text>
</View>);
