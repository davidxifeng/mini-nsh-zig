import { mount, View } from "nsh";
import { ImageLightbox } from "./src/components/ImageLightbox";
import { openImageLightbox } from "./src/store/lightbox";

function show() {
  openImageLightbox({
    id:"frame", name:"zoom.png",
    dataUri:"data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAADAAAAAYCAIAAAAzn+mLAAAAQ0lEQVR4nM3OQQEAIBCAMKSFxY1oDv9XQJZga59LicRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjL8D0wPSowHF7OGUJQAAAABJRU5ErkJggg==",
  });
}
mount(() => <View>
  <View testID="show" onPress={show}/>
  <ImageLightbox/>
</View>);
