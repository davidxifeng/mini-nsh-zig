import { mount, View, Text, signal } from "nsh";
import { Carousel, CarouselContent, CarouselItem, CarouselPrevious, CarouselNext } from "nsh/base";

const order = signal(["a","b","c"]);
const shown = signal(true);
const events = signal("");
mount(() => <View>
  <If when={shown()}>
    <Carousel testID="deck" looping onChange={e=>events.update(s=>s+e.index)}>
      <CarouselContent testID="track" style={{width:100,height:40}}>
        <Each of={order()} key={item=>item}>
          {item=><CarouselItem testID={item()} style={{width:100,height:40}}>
            <Text>{item()}</Text>
          </CarouselItem>}
        </Each>
      </CarouselContent>
      <CarouselPrevious testID="prev"><Text>Previous</Text></CarouselPrevious>
      <CarouselNext testID="next"><Text>Next</Text></CarouselNext>
    </Carousel>
  </If>
  <Text onPress={()=>order.set(["c","b","a"])}>Reverse</Text>
  <Text onPress={()=>order.set(["c"])}>Shrink</Text>
  <Text onPress={()=>shown.set(false)}>Remove</Text>
  <Text>Changes{events()}.</Text>
</View>);
