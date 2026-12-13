import { List, View, Text, Scroll, mount, signal, type ListRef, type ScrollRef } from "nsh";

let feed!: ListRef, page!: ScrollRef;
const open = signal(true), height = signal(40), header = signal(60);
const data = {length:10000, at:(i:number)=>i};

mount(() => <View>
  <Scroll ref={page} testID="page" style={{height:120}}>
    <View style={{height:header()}}/>
    {open() && <View style={{paddingTop:20}}>
      <List ref={feed} viewport="parent" testID="feed" of={data}
        estimatedItemSize={40} overscan={0} stickyHeaderIndices={[0,100]}>
        {item=><View testID={"item-"+item()} style={{height:item()===1 ? height() : 40}}>
          <Text style={{width:120}}>Row {item()}</Text>
        </View>}
      </List>
    </View>}
    <View testID="tail" style={{height:160}}/>
  </Scroll>
  <View testID="jump" onPress={()=>feed.scrollToIndex({index:150,animated:false})}/>
  <View testID="end" onPress={()=>feed.scrollToEnd({animated:false})}/>
  <View testID="down" onPress={()=>page.scrollTo({y:400090})}/>
  <View testID="grow" onPress={()=>height.set(70)}/>
  <View testID="header" onPress={()=>header.set(20)}/>
  <View testID="close" onPress={()=>open.set(false)}/>
</View>);
