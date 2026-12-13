import { mount, Scroll, View, signal, type ViewRef, type ScrollRef } from "nsh";

let inner!: ScrollRef, item!: ViewRef, last!: ViewRef, side!: ViewRef, photo!: ViewRef;
const head = signal(130);
mount(() => <View>
  <Scroll testID="outer" style={{width:200,height:120}}>
    <View style={{height:head()}}/>
    <Scroll testID="inner" ref={inner} style={{width:200,height:80}} contentInset={{bottom:10}}>
      <View style={{height:160}}/>
      <View testID="item" ref={item} onPress={()=>{}} style={{height:20}}/>
      <View style={{height:120}}/>
      <View ref={last} style={{height:20}}/>
    </Scroll>
    <View style={{height:220}}/>
  </Scroll>
  <Scroll testID="strip" horizontal style={{width:100,height:50}}>
    <View style={{width:170}}/><View ref={side} style={{width:30}}/><View style={{width:100}}/>
  </Scroll>
  <Scroll testID="zoom" zoomScale={2} minimumZoomScale={1} maximumZoomScale={4} style={{width:100,height:100}}>
    <View style={{height:80}}/><View ref={photo} style={{height:20}}/><View style={{height:200}}/>
  </Scroll>
  <View testID="center" onPress={() => {head.set(160); item.reveal({vertical:"center",animated:false})}}/>
  <View testID="animate" onPress={() => item.reveal()}/>
  <View testID="end" onPress={() => last.reveal({animated:false})}/>
  <View testID="order" onPress={() => {
    item.reveal({animated:false});
    inner.scrollTo({y:240,animated:false});
    item.reveal({vertical:"nearest",animated:false});
  }}/>
  <View testID="side" onPress={() => side.reveal({animated:false})}/>
  <View testID="align" onPress={() => side.reveal({horizontal:"center",animated:false})}/>
  <View testID="zoomed" onPress={() => photo.reveal({vertical:"end",animated:false})}/>
</View>);
