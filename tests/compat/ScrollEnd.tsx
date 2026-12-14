import {Scroll,Text,View,mount,signal,type ScrollRef} from "nsh";
let col!:ScrollRef, row!:ScrollRef;
const size = signal(100);
const x = signal(0), y = signal(0);
mount(()=><View>
  <Scroll ref={v=>col=v} testID="col" contentInset={{bottom:8}} style={{width:100,height:100}}
    onScroll={e=>y.set(e.offset.y)}><View style={{height:size()}}/></Scroll>
  <Scroll ref={v=>row=v} horizontal testID="row" contentInset={{right:10}} style={{width:100,height:40}}
    onScroll={e=>x.set(e.offset.x)}><View style={{width:size(),height:40}}/></Scroll>
  <Text onPress={()=>{size.set(400);col.scrollToEnd({animated:false});row.scrollToEnd({animated:false});}}>grow</Text>
  <Text onPress={()=>{col.scrollToEnd();col.scrollTo({y:40});row.scrollTo({x:10});row.scrollToEnd();}}>order</Text>
  <Text>{x()+"/"+y()}</Text>
</View>);
