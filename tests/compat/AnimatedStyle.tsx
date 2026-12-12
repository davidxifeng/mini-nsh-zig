import { Animated, AnimatedValue, Easing, mount, signal, Text, View } from "nsh";
const amount = new AnimatedValue(0);
const size = amount.interpolate({inputRange:[0,0.5,1],outputRange:[1,1.5,3],extrapolate:"clamp"});
const offset = Animated.add(amount.mul(100), 3);
const animated = signal(true);
mount(() => <View>
  <View testID="moving" style={animated() ? {width:80,height:20,opacity:amount,
    transform:[{translateX:offset},{translateY:amount.mul(-10)}]} : {width:80,height:20,opacity:0.8}} />
  <View testID="scaled" style={{width:50,height:40, transform:[{scale:size}]}}/>
  <Text testID="go" onPress={() => {void amount.timing(1,{duration:200,easing:Easing.linear});}}>Start</Text>
  <Text testID="switch" onPress={() => animated.set(!animated())}>Toggle</Text>
</View>);
