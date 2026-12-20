package funkin.backend.system;

import flixel.FlxGame;
import flixel.FlxG;
import funkin.backend.system.modules.AntiCrash;

class FunkinGame extends FlxGame {
	var skipNextTickUpdate:Bool = false;
	public override function switchState() {
		super.switchState();
		draw();
		_total = ticks = getTicks();
		skipNextTickUpdate = true;
	}

	public override function onEnterFrame(t) {
		if (skipNextTickUpdate != (skipNextTickUpdate = false))
			_total = ticks = getTicks();
		super.onEnterFrame(t);
	}

	override function step():Void {
		try {
			super.step();
		} catch (e:Dynamic) {
			AntiCrash.handleError(e, "update");
		}
	}

	override function draw():Void {
		try {
			super.draw();
		} catch (e:Dynamic) {
			try {
				FlxG.cameras.unlock();
			} catch (_:Dynamic) {}
			AntiCrash.handleError(e, "draw");
		}
	}
}
