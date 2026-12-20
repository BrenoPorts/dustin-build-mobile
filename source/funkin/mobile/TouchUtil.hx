package funkin.mobile;

import flixel.FlxBasic;
import flixel.FlxCamera;
import flixel.FlxG;
import flixel.FlxObject;
import flixel.input.FlxPointer;
import flixel.math.FlxPoint;
#if FLX_TOUCH
import flixel.input.touch.FlxTouch;
#end

@:access(flixel.input.FlxPointer)
class TouchUtil
{
	public static inline function gameXOf(pointer:FlxPointer):Float
		return pointer._globalScreenX;

	public static inline function gameYOf(pointer:FlxPointer):Float
		return pointer._globalScreenY;

	public static inline var DEFAULT_STEP_SIZE:Float = 80;
	public static inline var DEFAULT_TAP_DISTANCE:Float = 40;
	public static inline var DEFAULT_SWIPE_DISTANCE:Float = 70;

	static inline var NO_POINTER:Int = -1;
	static inline var MOUSE_POINTER:Int = -2;

	public static var tapDistance:Float = DEFAULT_TAP_DISTANCE;
	public static var swipeDistance:Float = DEFAULT_SWIPE_DISTANCE;
	public static var stepSize:Float = DEFAULT_STEP_SIZE;
	public static var tapMaxTime:Float = 0.6;
	public static var touchPadding:Float = 14;
	public static var longPressTime:Float = 0.5;
	public static var momentumEnabled:Bool = true;
	public static var momentumFriction:Float = 5;
	public static var momentumMinSpeed:Float = 450;
	public static var maxStepsPerFrame:Int = 3;
	public static var firstStepRatio:Float = 0.6;
	public static var flickSpeed:Float = 900;
	public static var velocitySmoothing:Float = 0.03;

	public static var pressed(get, never):Bool;
	public static var justPressed(get, never):Bool;
	public static var justReleased(get, never):Bool;

	public static var tapped(get, never):Bool;
	public static var longPressed(get, never):Bool;
	public static var swipeUp(get, never):Bool;
	public static var swipeDown(get, never):Bool;
	public static var swipeLeft(get, never):Bool;
	public static var swipeRight(get, never):Bool;

	public static var verticalScroll(get, never):Int;
	public static var horizontalScroll(get, never):Int;

	public static var dragging(get, never):Bool;
	public static var scrolling(get, never):Bool;
	public static var dragX(get, never):Float;
	public static var dragY(get, never):Float;
	public static var deltaX(get, never):Float;
	public static var deltaY(get, never):Float;
	public static var x(get, never):Float;
	public static var y(get, never):Float;

	static var initialized:Bool = false;
	static var frame:Int = 0;
	static var lastFrame:Int = -1;

	static var pointerID:Int = NO_POINTER;
	static var tracking:Bool = false;
	static var moved:Bool = false;
	static var axis:Int = 0;
	static var startX:Float = 0;
	static var startY:Float = 0;
	static var lastX:Float = 0;
	static var lastY:Float = 0;
	static var startTime:Float = 0;
	static var pendingY:Float = 0;
	static var velocityY:Float = 0;
	static var velocityX:Float = 0;
	static var horizontalFired:Bool = false;
	static var longPressFired:Bool = false;
	static var stoppedMomentum:Bool = false;
	static var momentumY:Float = 0;
	static var stepsEmitted:Int = 0;

	static var _tapped:Bool = false;
	static var _longPressed:Bool = false;
	static var _justPressed:Bool = false;
	static var _justReleased:Bool = false;
	static var _swipeX:Int = 0;
	static var _swipeY:Int = 0;
	static var _stepsY:Int = 0;
	static var _deltaX:Float = 0;
	static var _deltaY:Float = 0;

	public static function init()
	{
		if (initialized)
			return;
		initialized = true;
		FlxG.signals.preUpdate.add(onPreUpdate);
		FlxG.signals.postUpdate.add(refresh);
		FlxG.signals.preStateSwitch.add(onStateSwitch);
		FlxG.signals.focusLost.add(reset);
	}

	static function onStateSwitch()
	{
		stepSize = DEFAULT_STEP_SIZE;
		tapDistance = DEFAULT_TAP_DISTANCE;
		swipeDistance = DEFAULT_SWIPE_DISTANCE;
		reset();
	}

	public static function reset()
	{
		pointerID = NO_POINTER;
		tracking = false;
		moved = false;
		axis = 0;
		pendingY = 0;
		velocityY = 0;
		velocityX = 0;
		horizontalFired = false;
		longPressFired = false;
		stoppedMomentum = false;
		momentumY = 0;
		stepsEmitted = 0;
		clearFrame();
	}

	public static function stopMomentum()
	{
		momentumY = 0;
		pendingY = 0;
	}

	static function clearFrame()
	{
		_tapped = false;
		_longPressed = false;
		_justPressed = false;
		_justReleased = false;
		_swipeX = 0;
		_swipeY = 0;
		_stepsY = 0;
		_deltaX = 0;
		_deltaY = 0;
	}

	public static function getPointer():FlxPointer
	{
		#if FLX_TOUCH
		if (pointerID >= 0)
		{
			var touch = findTouch(pointerID);
			if (touch != null)
				return touch;
		}
		var list = FlxG.touches.list;
		if (list.length > 0)
			return list[list.length - 1];
		#end
		#if FLX_MOUSE
		return FlxG.mouse;
		#else
		return null;
		#end
	}

	public static function getWorldPosition(?camera:FlxCamera, ?result:FlxPoint):FlxPoint
	{
		var pointer = getPointer();
		if (result == null)
			result = FlxPoint.get();
		if (pointer == null)
			return result.set();
		return pointer.getWorldPosition(camera != null ? camera : FlxG.camera, result);
	}

	public static function overlaps(object:FlxBasic, ?camera:FlxCamera):Bool
	{
		if (object == null || !object.exists || ExternalInput.touchDisabled)
			return false;
		var pointer = getPointer();
		if (pointer == null)
			return false;
		if (object is FlxObject)
		{
			var obj:FlxObject = cast object;
			var cam = camera != null ? camera : obj.camera;
			var point = pointer.getWorldPosition(cam);
			var screen = obj.getScreenPosition(null, cam);
			var px = point.x - cam.scroll.x;
			var py = point.y - cam.scroll.y;
			var result = px >= screen.x - touchPadding && px < screen.x + obj.width + touchPadding && py >= screen.y - touchPadding && py < screen.y + obj.height + touchPadding;
			screen.put();
			point.put();
			return result;
		}
		return pointer.overlaps(object, camera);
	}

	public static function pickRow<T:FlxObject>(objects:Array<T>, ?camera:FlxCamera, padding:Float = 24):Int
	{
		if (objects == null || ExternalInput.touchDisabled)
			return -1;
		var pointer = getPointer();
		if (pointer == null)
			return -1;
		var best = -1;
		var bestDistance = Math.POSITIVE_INFINITY;
		var point = FlxPoint.get();
		var screen = FlxPoint.get();
		for (index => obj in objects)
		{
			if (obj == null || !obj.exists || !obj.visible)
				continue;
			var cam = camera != null ? camera : obj.camera;
			pointer.getWorldPosition(cam, point);
			obj.getScreenPosition(screen, cam);
			var py = point.y - cam.scroll.y;
			if (py < screen.y - padding || py > screen.y + obj.height + padding)
				continue;
			var distance = Math.abs(py - (screen.y + obj.height / 2));
			if (distance < bestDistance)
			{
				bestDistance = distance;
				best = index;
			}
		}
		screen.put();
		point.put();
		return best;
	}

	public static function tappedRow<T:FlxObject>(objects:Array<T>, ?camera:FlxCamera, padding:Float = 24):Int
		return tapped ? pickRow(objects, camera, padding) : -1;

	public static function pressedOn(object:FlxBasic, ?camera:FlxCamera):Bool
		return justPressed && overlaps(object, camera);

	public static function tappedOn(object:FlxBasic, ?camera:FlxCamera):Bool
		return tapped && overlaps(object, camera);

	public static function longPressedOn(object:FlxBasic, ?camera:FlxCamera):Bool
		return longPressed && overlaps(object, camera);

	public static function tappedLeftHalf(object:FlxObject, ?camera:FlxCamera):Bool
	{
		if (!tappedOn(object, camera))
			return false;
		var cam = camera != null ? camera : object.camera;
		var point = getWorldPosition(cam);
		var screen = object.getScreenPosition(null, cam);
		var result = point.x - cam.scroll.x < screen.x + object.width * 0.5;
		screen.put();
		point.put();
		return result;
	}

	#if FLX_TOUCH
	static function findTouch(id:Int):FlxTouch
	{
		for (touch in FlxG.touches.list)
			if (touch.touchPointID == id)
				return touch;
		return null;
	}
	#end

	static function blockedByButton(pointer:FlxPointer):Bool
	{
		if (MobileButton.instances.length == 0)
			return false;
		var point = FlxPoint.get();
		var result = false;
		for (button in MobileButton.instances)
		{
			if (button == null || !button.enabled || !button.exists || !button.alive || !button.visible)
				continue;
			var cam = button.camera;
			if (button.touchHits(pointer.getWorldPosition(cam, point), cam))
			{
				result = true;
				break;
			}
		}
		point.put();
		return result;
	}

	static function startTracking(id:Int, pointer:FlxPointer, now:Float)
	{
		pointerID = id;
		tracking = true;
		moved = false;
		axis = 0;
		startX = lastX = funkin.mobile.TouchUtil.gameXOf(pointer);
		startY = lastY = funkin.mobile.TouchUtil.gameYOf(pointer);
		startTime = now;
		pendingY = 0;
		velocityY = 0;
		velocityX = 0;
		horizontalFired = false;
		longPressFired = false;
		stoppedMomentum = momentumY != 0;
		momentumY = 0;
		stepsEmitted = 0;
		_justPressed = true;
	}

	static function findNewPress(now:Float)
	{
		#if FLX_TOUCH
		var list = FlxG.touches.list;
		if (list.length > 0)
		{
			for (touch in list)
				if (touch.justPressed && !blockedByButton(touch))
				{
					startTracking(touch.touchPointID, touch, now);
					return;
				}
			return;
		}
		#end
		#if FLX_MOUSE
		if (FlxG.mouse.justPressed && !blockedByButton(FlxG.mouse))
			startTracking(MOUSE_POINTER, FlxG.mouse, now);
		#end
	}

	static function trackedPointer():FlxPointer
	{
		#if FLX_MOUSE
		if (pointerID == MOUSE_POINTER)
			return FlxG.mouse;
		#end
		#if FLX_TOUCH
		if (pointerID >= 0)
			return findTouch(pointerID);
		#end
		return null;
	}

	static function trackedState(pointer:FlxPointer):Int
	{
		#if FLX_MOUSE
		if (pointerID == MOUSE_POINTER)
			return FlxG.mouse.justReleased ? 2 : (FlxG.mouse.pressed ? 1 : 0);
		#end
		#if FLX_TOUCH
		if (pointer != null)
		{
			var touch:FlxTouch = cast pointer;
			return touch.justReleased ? 2 : (touch.pressed ? 1 : 0);
		}
		#end
		return 0;
	}

	static function onPreUpdate()
		frame++;

	static function refresh()
	{
		if (lastFrame == frame)
			return;
		lastFrame = frame;
		clearFrame();

		if (ExternalInput.touchDisabled)
		{
			tracking = false;
			pointerID = NO_POINTER;
			momentumY = 0;
			pendingY = 0;
			return;
		}

		var elapsed = Math.max(FlxG.elapsed, 0.0001);
		var now = haxe.Timer.stamp();

		if (!tracking)
			findNewPress(now);

		if (tracking)
		{
			var pointer = trackedPointer();
			var state = trackedState(pointer);
			if (pointer == null || state == 0)
			{
				tracking = false;
				pointerID = NO_POINTER;
				pendingY = 0;
			}
			else
			{
				updateTracking(pointer, elapsed, now);
				if (state == 2)
					release(pointer, now);
			}
		}

		if (!tracking && momentumY != 0)
		{
			pendingY += momentumY * elapsed;
			momentumY *= Math.exp(-momentumFriction * elapsed);
			if (Math.abs(momentumY) < momentumMinSpeed * 0.5)
			{
				momentumY = 0;
				pendingY = 0;
			}
			else
				emitSteps();
		}
	}

	static function updateTracking(pointer:FlxPointer, elapsed:Float, now:Float)
	{
		var px:Float = funkin.mobile.TouchUtil.gameXOf(pointer);
		var py:Float = funkin.mobile.TouchUtil.gameYOf(pointer);
		_deltaX = px - lastX;
		_deltaY = py - lastY;
		lastX = px;
		lastY = py;

		var totalX = px - startX;
		var totalY = py - startY;
		if (!moved && (Math.abs(totalX) > tapDistance || Math.abs(totalY) > tapDistance))
		{
			moved = true;
			axis = Math.abs(totalY) >= Math.abs(totalX) ? 1 : 2;
			if (axis == 1)
				pendingY = -totalY;
		}
		else if (moved && axis == 1)
			pendingY -= _deltaY;

		var blend = 1 - Math.exp(-elapsed / Math.max(velocitySmoothing, 0.001));
		velocityX += (_deltaX / elapsed - velocityX) * blend;
		velocityY += (-_deltaY / elapsed - velocityY) * blend;

		if (!moved && !longPressFired && !stoppedMomentum && now - startTime >= longPressTime)
		{
			longPressFired = true;
			_longPressed = true;
		}

		if (moved && axis == 1)
			emitSteps();
		else if (moved && axis == 2 && !horizontalFired && Math.abs(totalX) >= swipeDistance)
		{
			horizontalFired = true;
			_swipeX = totalX > 0 ? 1 : -1;
		}
	}

	static function release(pointer:FlxPointer, now:Float)
	{
		tracking = false;
		_justReleased = true;
		var dx:Float = funkin.mobile.TouchUtil.gameXOf(pointer) - startX;
		var dy:Float = funkin.mobile.TouchUtil.gameYOf(pointer) - startY;
		var absX:Float = Math.abs(dx);
		var absY:Float = Math.abs(dy);

		if (!moved)
		{
			if (!stoppedMomentum && !longPressFired && absX <= tapDistance && absY <= tapDistance && now - startTime <= tapMaxTime)
				_tapped = true;
		}
		else if (axis == 2)
		{
			if (!horizontalFired && (absX >= swipeDistance || (absX >= swipeDistance * 0.5 && Math.abs(velocityX) >= flickSpeed)))
				_swipeX = dx > 0 ? 1 : -1;
			horizontalFired = true;
		}
		else if (axis == 1)
		{
			if (stepsEmitted == 0 && (absY >= swipeDistance || (absY >= swipeDistance * 0.5 && Math.abs(velocityY) >= flickSpeed)))
			{
				_swipeY = dy > 0 ? 1 : -1;
				if (_stepsY == 0)
					_stepsY = -_swipeY;
			}
			if (momentumEnabled && Math.abs(velocityY) >= momentumMinSpeed)
				momentumY = velocityY;
		}
		pendingY = 0;
	}

	static function emitSteps()
	{
		var size = Math.max(10, stepSize);
		while (Math.abs(_stepsY) < maxStepsPerFrame)
		{
			var threshold = stepsEmitted == 0 ? size * firstStepRatio : size;
			if (Math.abs(pendingY) < threshold)
				break;
			var direction = pendingY > 0 ? 1 : -1;
			_stepsY += direction;
			pendingY -= direction * threshold;
			stepsEmitted++;
		}
	}

	static function get_pressed():Bool
	{
		if (ExternalInput.touchDisabled)
			return false;
		#if FLX_TOUCH
		for (touch in FlxG.touches.list)
			if (touch.pressed)
				return true;
		#end
		#if FLX_MOUSE
		return FlxG.mouse.pressed;
		#else
		return false;
		#end
	}

	static function get_justPressed():Bool
	{
		refresh();
		return _justPressed;
	}

	static function get_justReleased():Bool
	{
		refresh();
		return _justReleased;
	}

	static function get_tapped():Bool
	{
		refresh();
		return _tapped;
	}

	static function get_longPressed():Bool
	{
		refresh();
		return _longPressed;
	}

	static function get_swipeUp():Bool
	{
		refresh();
		return _swipeY < 0;
	}

	static function get_swipeDown():Bool
	{
		refresh();
		return _swipeY > 0;
	}

	static function get_swipeLeft():Bool
	{
		refresh();
		return _swipeX < 0;
	}

	static function get_swipeRight():Bool
	{
		refresh();
		return _swipeX > 0;
	}

	static function get_verticalScroll():Int
	{
		refresh();
		return _stepsY;
	}

	static function get_horizontalScroll():Int
	{
		refresh();
		return -_swipeX;
	}

	static function get_dragging():Bool
	{
		refresh();
		return tracking && moved;
	}

	static function get_scrolling():Bool
	{
		refresh();
		return (tracking && moved && axis == 1) || momentumY != 0;
	}

	static function get_dragX():Float
	{
		refresh();
		return lastX - startX;
	}

	static function get_dragY():Float
	{
		refresh();
		return lastY - startY;
	}

	static function get_deltaX():Float
	{
		refresh();
		return _deltaX;
	}

	static function get_deltaY():Float
	{
		refresh();
		return _deltaY;
	}

	static function get_x():Float
	{
		refresh();
		return lastX;
	}

	static function get_y():Float
	{
		refresh();
		return lastY;
	}
}
