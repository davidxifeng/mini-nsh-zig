import { mount, View, Text, signal } from "nsh";
import { Dialog } from "nsh/base";

const open = signal(false), locked = signal(true), second = signal(false);
const log = signal("Ready");
const note = (label:string) => log.update(s => s+" "+label);
mount(() => <View style={{width:600,height:400}}>
  <Text>{log()}</Text>
  <View style={{margin:30,width:150,height:30}}>
    <Dialog open={open()} animation="none" testID="popup" accessibilityLabel="Rename"
      accessibilityDescription={locked() ? "Locked" : undefined}
      backdropTestID="shade" backdropStyle={{backgroundColor:"rgba(44,42,38,0.28)"}}
      style={{width:420,height:100,margin:"auto",alignSelf:"center"}}
      closeOnBackdropPress={!locked()} closeOnEscape={!locked()}
      onOpen={() => note("open")} onClose={() => note("close")}
      onCancel={() => note("attempt")} onOpenChange={e => note(e.reason)}>
      <Text>Rename draft</Text>
      <Text testID="unlock" onPress={() => locked.set(false)}>Unlock</Text>
      <Text testID="next" onPress={() => second.set(true)}>Another</Text>
    </Dialog>
  </View>
  <Dialog open={second()} testID="confirm" role="alertdialog" animation="fade"
      class="m-auto w-[160px] h-20" backdropClass="bg-transparent" backdropTestID="shade2"
      onOpenChange={e => second.set(e.open)}>
    <Text>Confirm?</Text>
  </Dialog>
  <View testID="page" style={{position:"absolute",inset:0}} onPress={() => open.set(true)}/>
  <Text testID="hide" onPress={() => open.set(false)}>Hide</Text>
</View>);
