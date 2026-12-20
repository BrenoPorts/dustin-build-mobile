package funkin.options.categories;

class MobileOptions extends TreeMenuScreen {
	public function new() {
		super('optionsTree.mobile-name', 'optionsTree.mobile-desc', 'MobileOptions.');

		add(new ArrayOption(getNameID('hapticsMode'), getDescID('hapticsMode'), funkin.mobile.Haptics.MODES, funkin.mobile.Haptics.MODES, 'hapticsMode', (_) -> funkin.mobile.Haptics.preview()));
		add(new NumOption(getNameID('hapticsIntensity'), getDescID('hapticsIntensity'), funkin.mobile.Haptics.MIN_INTENSITY, funkin.mobile.Haptics.MAX_INTENSITY, 0.1, 'hapticsIntensity', (_) -> funkin.mobile.Haptics.preview()));

		var unlockOption:TextOption = null;
		var confirming:Bool = false;
		add(unlockOption = new TextOption(getNameID('unlockAll'), getDescID('unlockAll'), '', () -> {
			if (!confirming) {
				confirming = true;
				unlockOption.suffix = TU.translate(getID('unlockAll-confirm'));
				CoolUtil.playMenuSFX(SCROLL);
				return;
			}
			confirming = false;
			unlockAll();
			unlockOption.suffix = TU.translate(getID('unlockAll-done'));
			CoolUtil.playMenuSFX(CONFIRM);
		}));
	}

	public static function unlockAll() {
		#if GLOBAL_SCRIPT
		funkin.backend.scripting.GlobalScript.call("onUnlockAll");
		#end
		funkin.savedata.FunkinSave.flush();
		FlxG.save.flush();
	}
}
