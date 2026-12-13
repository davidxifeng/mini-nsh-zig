import { mount, signal, Text, View } from "nsh";
import { Link } from "nsh/base";

const wide = signal(true);
mount(() => <View testID="parent" style={{width:140,height:90,padding:30}}>
  <Link testID="target" href="/local" openWith="app"
    style={{width:50,height:20}} hitSlop={wide() ? 8 : {left:2}}
    onOpen={({href}) => wide.set(href !== "/local")}>
    <Text>{wide() ? "Wide" : "Narrow"}</Text>
  </Link>
</View>);
