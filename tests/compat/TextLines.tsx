import { Text, View, mount, signal } from "nsh";
const more = signal(false);
const right = signal(false);
const title = "長いファイル名 😀 这是很长的文件名 with an extension.md";
mount(() => <View style={{width:112}}>
  <Text testID="title" class="line-clamp-1 leading-5" style={{
    textAlign:right() ? "right" : "center",textOverflow:"ellipsis-middle",
    numberOfLines:more() ? 2 : 1,letterSpacing:1,
  }}>{title}</Text>
  <Text testID="plain" class="font-mono line-clamp-1 text-clip leading-[22px] tracking-[0.14em]">A long static label for the studio</Text>
  <Text testID="reset" class="line-clamp-1 leading-4" style={{numberOfLines:0,width:112}}>{"一\n二\n三"}</Text>
  <View testID="align" onPress={() => right.set(!right())}><Text>Align</Text></View>
  <View testID="toggle" onPress={() => more.set(!more())}><Text>Toggle</Text></View>
</View>);
