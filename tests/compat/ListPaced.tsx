import { List, Text, mount } from "nsh";

const rows = Array.from({ length: 100 }, (_, id) => id);
mount(() => <List testID="feed" each={rows} itemHeight={40} overscan={6} style={{height:120}}>
  {row => <Text>Row {row()}</Text>}
</List>);
