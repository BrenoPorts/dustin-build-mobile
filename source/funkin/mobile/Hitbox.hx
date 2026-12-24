package funkin.mobile;

import flixel.FlxBasic;
import flixel.FlxCamera;
import flixel.FlxG;
import flixel.FlxSprite;
import flixel.math.FlxPoint;

class Hitbox extends FlxBasic
{
	public static var instance:Hitbox;

	public static var ARROWS_SCALE_FACTOR:Float = 1.95;
	public static var ARROWS_SPACING_FACTOR:Float = 2.8;
	public static var ARROWS_X_OFFSET:Float = 48;
	public static var ARROWS_SHIFT:Float = 35;
	public static var ARROWS_CENTER_OFFSET:Float = 42;
	public static var ARROWS_Y_OFFSET:Float = 24;
	public static var ARROWS_BOTTOM_RATIO:Float = 0.95;
	public static var ARROWS_HIT_WIDTH:Float = 2.7;
	public static var ARROWS_HIT_HEIGHT:Float = 8;
	public static var ARROWS_HIT_TOP:Float = 220;
	public static var STICKY_SLACK:Float = 30;
	public static var LANE_HYSTERESIS:Float = 0.35;
	public static var EDGE_REACH:Float = 1.25;
	public static var TOP_DEADZONE:Float = 0.08;
	public static var OPPONENT_MINI_SCALE:Float = 0.4;
	public static var OPPONENT_X_OFFSET:Float = 30;

	public var keyCount(default, null):Int = 4;
	public var enabled:Bool = true;

	public var arrowTargets:Void->Array<FlxSprite> = null;
	public var arrowCamera:FlxCamera = null;

	var pressedLanes:Array<Bool> = [];
	var justPressedLanes:Array<Bool> = [];
	var justReleasedLanes:Array<Bool> = [];
	var lastPressedLanes:Array<Bool> = [];

	var touchLanes:Map<Int, Int> = new Map();
	var blockedTouches:Map<Int, Bool> = new Map();

	var lastFrame:Int = -1;
	var updateFrame:Int = 0;

	public function new(keyCount:Int = 4)
	{
		super();
		instance = this;
		setKeyCount(keyCount);
		FlxG.signals.preUpdate.add(onPreUpdate);
	}

	public static function isArrowsMode():Bool
		return #if mobile !ExternalInput.connected #else false #end;

	public static function getArrowsAmplification():Float
	{
		var initialRatio = FlxG.initialWidth / FlxG.initialHeight;
		if (initialRatio <= 0 || FlxG.height <= 0)
			return 1;
		return (FlxG.width / FlxG.height) / initialRatio;
	}

	public static function getArrowsScale():Float
		return FlxG.initialWidth > 0 ? ARROWS_SCALE_FACTOR * FlxG.initialHeight / FlxG.initialWidth : 1;

	public static function getArrowsSpacing():Float
		return FlxG.initialWidth > 0 ? ARROWS_SPACING_FACTOR * FlxG.initialHeight / FlxG.initialWidth : 1;

	public static function getOpponentScale():Float
		return OPPONENT_MINI_SCALE * getArrowsAmplification();

	public function setKeyCount(count:Int)
	{
		if (count < 1)
			count = 1;
		keyCount = count;
		touchLanes.clear();
		pressedLanes = [for (_ in 0...keyCount) false];
		justPressedLanes = [for (_ in 0...keyCount) false];
		justReleasedLanes = [for (_ in 0...keyCount) false];
		lastPressedLanes = [for (_ in 0...keyCount) false];
	}

	public function ensureKeyCount(count:Int)
	{
		if (count != keyCount && count > 0)
			setKeyCount(count);
	}

	function onPreUpdate()
		updateFrame++;

	function refresh()
	{
		if (lastFrame == updateFrame)
			return;
		lastFrame = updateFrame;

		for (i in 0...keyCount)
		{
			lastPressedLanes[i] = pressedLanes[i];
			pressedLanes[i] = false;
			justPressedLanes[i] = false;
			justReleasedLanes[i] = false;
		}

		var currentLanes:Map<Int, Int> = new Map();
		if (ExternalInput.touchDisabled || !enabled)
		{
			touchLanes = currentLanes;
			blockedTouches.clear();
			for (i in 0...keyCount)
				if (lastPressedLanes[i])
					justReleasedLanes[i] = true;
			return;
		}
		var world = FlxPoint.get();
		var camera = getArrowCamera();

		#if FLX_TOUCH
		for (touch in FlxG.touches.list)
		{
			if (touch.pressed || touch.justPressed)
			{
				touch.getWorldPosition(camera, world);
				processPointer(touch.touchPointID, funkin.mobile.TouchUtil.gameXOf(touch), funkin.mobile.TouchUtil.gameYOf(touch), world.x, world.y, touch.justPressed, currentLanes);
			}
			else if (touch.justReleased && !touchLanes.exists(touch.touchPointID))
			{
				touch.getWorldPosition(camera, world);
				processPointer(touch.touchPointID, funkin.mobile.TouchUtil.gameXOf(touch), funkin.mobile.TouchUtil.gameYOf(touch), world.x, world.y, true, new Map());
			}
		}
		#elseif FLX_MOUSE
		if (FlxG.mouse.pressed || FlxG.mouse.justPressed)
		{
			FlxG.mouse.getWorldPosition(camera, world);
			processPointer(-1, funkin.mobile.TouchUtil.gameXOf(FlxG.mouse), funkin.mobile.TouchUtil.gameYOf(FlxG.mouse), world.x, world.y, FlxG.mouse.justPressed, currentLanes);
		}
		#end

		world.put();
		touchLanes = currentLanes;
		for (id in [for (key in blockedTouches.keys()) key])
			if (!currentLanes.exists(id))
				blockedTouches.remove(id);

		for (i in 0...keyCount)
		{
			if (justPressedLanes[i])
				pressedLanes[i] = true;
			if (lastPressedLanes[i] && !pressedLanes[i])
				justReleasedLanes[i] = true;
		}
	}

	function processPointer(id:Int, x:Float, y:Float, worldX:Float, worldY:Float, justPressed:Bool, currentLanes:Map<Int, Int>)
	{
		if (justPressed)
			blockedTouches.remove(id);
		if (blockedTouches.exists(id))
		{
			currentLanes.set(id, -1);
			return;
		}
		for (button in MobileButton.instances)
			if (button.containsScreenPoint(x, y))
			{
				if (justPressed)
				{
					blockedTouches.set(id, true);
					currentLanes.set(id, -1);
				}
				return;
			}

		if (MechanicButton.instance != null && MechanicButton.instance.containsWorldPoint(worldX, worldY))
		{
			if (justPressed)
			{
				blockedTouches.set(id, true);
				currentLanes.set(id, -1);
			}
			return;
		}

		var previous = touchLanes.exists(id) ? touchLanes.get(id) : -1;
		var lane = getLaneAt(worldX, worldY, justPressed ? -1 : previous);
		if (lane < 0 || lane >= keyCount)
			return;

		pressedLanes[lane] = true;
		if (justPressed || (previous != lane && !lastPressedLanes[lane]))
			justPressedLanes[lane] = true;
		currentLanes.set(id, lane);
	}

	function getArrowCamera():FlxCamera
		return arrowCamera != null ? arrowCamera : FlxG.camera;

	var laneCenters:Array<Float> = [];
	var laneIndices:Array<Int> = [];

	function getLaneAt(worldX:Float, worldY:Float, previous:Int = -1):Int
	{
		if (arrowTargets == null)
			return -1;
		var targets = arrowTargets();
		if (targets == null)
			return -1;

		var camera = getArrowCamera();
		if (worldY < camera.height * TOP_DEADZONE)
			return previous;

		var point = FlxPoint.get();
		laneCenters.resize(0);
		laneIndices.resize(0);
		var size = 0.0;
		for (i => target in targets)
		{
			if (target == null || !target.exists || !target.visible || i >= keyCount)
				continue;
			target.getScreenPosition(point, camera);
			laneCenters.push(point.x + target.width / 2);
			laneIndices.push(i);
			size = Math.max(size, target.width);
		}
		point.put();
		if (laneCenters.length == 0)
			return -1;

		var minCenter = Math.POSITIVE_INFINITY;
		var maxCenter = Math.NEGATIVE_INFINITY;
		for (center in laneCenters)
		{
			minCenter = Math.min(minCenter, center);
			maxCenter = Math.max(maxCenter, center);
		}
		var stride = laneCenters.length > 1 ? (maxCenter - minCenter) / (laneCenters.length - 1) : size * ARROWS_HIT_WIDTH;
		var reach = Math.max(stride, size) * EDGE_REACH;
		if (worldX < minCenter - reach || worldX > maxCenter + reach)
			return previous >= 0 && (worldX >= minCenter - reach - STICKY_SLACK && worldX <= maxCenter + reach + STICKY_SLACK) ? previous : -1;

		var best = -1;
		var bestDistance = Math.POSITIVE_INFINITY;
		var previousDistance = Math.POSITIVE_INFINITY;
		for (k => center in laneCenters)
		{
			var distance = Math.abs(worldX - center);
			if (laneIndices[k] == previous)
				previousDistance = distance;
			if (distance < bestDistance)
			{
				bestDistance = distance;
				best = laneIndices[k];
			}
		}
		if (previous >= 0 && best != previous && previousDistance - bestDistance < stride * LANE_HYSTERESIS)
			return previous;
		return best;
	}

	public function pressed(lane:Int):Bool
	{
		refresh();
		return lane >= 0 && lane < keyCount && pressedLanes[lane];
	}

	public function justPressed(lane:Int):Bool
	{
		refresh();
		return lane >= 0 && lane < keyCount && justPressedLanes[lane];
	}

	public function justReleased(lane:Int):Bool
	{
		refresh();
		return lane >= 0 && lane < keyCount && justReleasedLanes[lane];
	}

	public static inline function checkPressed(lane:Int, count:Int):Bool
		return instance != null && instance.exists && instance.keyCount == count && instance.pressed(lane);

	public static inline function checkJustPressed(lane:Int, count:Int):Bool
		return instance != null && instance.exists && instance.keyCount == count && instance.justPressed(lane);

	public static inline function checkJustReleased(lane:Int, count:Int):Bool
		return instance != null && instance.exists && instance.keyCount == count && instance.justReleased(lane);

	override function update(elapsed:Float)
	{
		super.update(elapsed);
		refresh();
	}

	override function destroy()
	{
		arrowTargets = null;
		arrowCamera = null;
		FlxG.signals.preUpdate.remove(onPreUpdate);
		if (instance == this)
			instance = null;
		super.destroy();
	}
}
