import { mount, View, signal } from "nsh";

const rows = signal(["a","b"]);
mount(() => <View>
  <View testID="card" class="w-[15px] max-md:w-[25px] max-lg:w-[35px] lg:w-[55px] md:w-[45px] h-[20px]"/>
  <View class="flex-row space-x-[10px] min-[640px]:space-x-[20px] w-[300px] h-[30px]">
    <Each of={rows()} key={key=>key}>
      {key => <View testID={key()} style={{width:50,height:30}}/>}
    </Each>
  </View>
  <View testID="third" onPress={()=>rows.set(["b","a","c"])}/>
  <View testID="single" onPress={()=>rows.set(["c"])}/>
</View>);
