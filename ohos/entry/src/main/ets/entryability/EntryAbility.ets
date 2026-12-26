import { FlutterAbility, FlutterEngine } from '@ohos/flutter_ohos';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';
import RhinePlatformPlugin from '../plugins/RhinePlatformPlugin';
import RhineAudioPlugin from '../plugins/RhineAudioPlugin';

export default class EntryAbility extends FlutterAbility {
  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine);
    GeneratedPluginRegistrant.registerWith(flutterEngine);
    flutterEngine.getPlugins()?.add(new RhinePlatformPlugin(this.context.getApplicationContext()));
    flutterEngine.getPlugins()?.add(new RhineAudioPlugin());
  }
}
