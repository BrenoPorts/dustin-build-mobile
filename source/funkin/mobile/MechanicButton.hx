package funkin.mobile;

import flixel.FlxBasic;
import flixel.FlxCamera;
import flixel.FlxG;
import flixel.FlxSprite;
import flixel.input.keyboard.FlxKey;
import flixel.math.FlxPoint;

class MechanicButton extends FlxBasic
{
	public static var instance:MechanicButton;

	public var keys:Array<FlxKey>;
	public var targets:Void->Array<FlxSprite> = null;
	public var targetCamera:FlxCamera = null;
	public var minWidthRatio:Float = 0.6;

	public var left(default, null):Float = 0;
	public var right(default, null):Float = 0;
	public var top(default, null):Float = 0;
	public var bottom(default, null):Float = 0;

	public var pressed(default, null):Bool = false;

	public function new(?keys:Array<FlxKey>)
	{
		super();
		this.keys = keys != null && keys.length > 0 ? keys : [FlxKey.SPACE];
		instance = this;
		FlxG.signals.preUpdate.add(onPreUpdate);
	}

	function getCamera():FlxCamera
		return targetCamera != null ? targetCamera : FlxG.camera;

	function layout():Bool
	{
		if (targets == null)
			return false;
		var list = targets();
		if (list == null)
			return false;
		var valid = [for (t in list) if (t != null && t.exists && t.visible) t];
		if (valid.length < 2)
			return false;
		valid.sort((a, b) -> a.x < b.x ? -1 : (a.x > b.x ? 1 : 0));

		var camera = getCamera();
		var point = FlxPoint.get();
		var half = Std.int(valid.length / 2);
		var leftStrum = valid[half - 1];
		var rightStrum = valid[half];

		leftStrum.getScreenPosition(point, camera);
		var leftCenter = point.x + leftStrum.width / 2;
		var leftEdge = leftCenter + leftStrum.width * Hitbox.ARROWS_HIT_WIDTH / 2;
		var topY = point.y;

		rightStrum.getScreenPosition(point, camera);
		var rightCenter = point.x + rightStrum.width / 2;
		var rightEdge = rightCenter - rightStrum.width * Hitbox.ARROWS_HIT_WIDTH / 2;
		topY = Math.min(topY, point.y);
		point.put();

		var size = Math.max(leftStrum.width, rightStrum.width);
		var center = (leftCenter + rightCenter) / 2;
		var halfWidth = Math.max((rightEdge - leftEdge) / 2, size * minWidthRatio / 2);
		left = center - halfWidth;
		right = center + halfWidth;
		top = topY - Hitbox.ARROWS_HIT_TOP;
		bottom = top + size * Hitbox.ARROWS_HIT_HEIGHT;
		return true;
	}

	public function containsWorldPoint(x:Float, y:Float):Bool
	{
		if (!exists || !active || ExternalInput.touchDisabled)
			return false;
		return x >= left && x <= right && y >= top && y <= bottom;
	}

	function onPreUpdate()
	{
		if (!exists)
			return;

		var touched = false;
		if (active && !ExternalInput.touchDisabled && layout())
		{
			var camera = getCamera();
			var world = FlxPoint.get();
			#if FLX_TOUCH
			for (touch in FlxG.touches.list)
				if ((touch.pressed || touch.justPressed) && containsWorldPoint(touch.getWorldPosition(camera, world).x, world.y))
				{
					touched = true;
					break;
				}
			#end
			#if FLX_MOUSE
			if (!touched #if FLX_TOUCH && FlxG.touches.list.length == 0 #end && (FlxG.mouse.pressed || FlxG.mouse.justPressed))
				touched = containsWorldPoint(FlxG.mouse.getWorldPosition(camera, world).x, world.y);
			#end
			world.put();
		}

		if (touched != pressed)
		{
			pressed = touched;
			setKeys(pressed);
		}
	}

	function setKeys(down:Bool)
	{
		#if FLX_KEYBOARD
		for (key in keys)
			@:privateAccess FlxG.keys.updateKeyStates(key, down);
		#end
	}

	override function destroy()
	{
		FlxG.signals.preUpdate.remove(onPreUpdate);
		if (pressed)
			setKeys(false);
		pressed = false;
		targets = null;
		targetCamera = null;
		if (instance == this)
			instance = null;
		super.destroy();
	}
}
