package funkin.mobile;

import flixel.FlxCamera;
import flixel.FlxG;
import flixel.FlxSprite;
import flixel.group.FlxSpriteGroup.FlxTypedSpriteGroup;
import flixel.input.touch.FlxTouch;
import flixel.math.FlxAngle;
import flixel.math.FlxPoint;
import flixel.tweens.FlxEase;
import flixel.tweens.FlxTween;

class TouchPointerPlugin extends FlxTypedSpriteGroup<TouchPointer>
{
	public static var enabled(default, set):Bool = true;

	static var instance:TouchPointerPlugin = null;
	static var pointerCamera:FlxCamera;

	public static function initialize():Void
	{
		#if FLX_TOUCH
		if (instance != null)
			return;
		pointerCamera = new FlxCamera();
		pointerCamera.bgColor.alpha = 0;
		instance = new TouchPointerPlugin();
		instance.cameras = [pointerCamera];

		FlxG.cameras.add(pointerCamera, false);
		FlxG.plugins.drawOnTop = true;
		FlxG.plugins.add(instance);

		FlxG.cameras.cameraAdded.add(moveCameraToTop);
		FlxG.cameras.cameraRemoved.add(function(camera:FlxCamera)
		{
			if (camera == pointerCamera && !camera.exists)
			{
				pointerCamera = new FlxCamera();
				pointerCamera.bgColor.alpha = 0;
				instance.cameras = [pointerCamera];
			}
			moveCameraToTop(null);
		});
		FlxG.signals.preStateSwitch.add(() -> instance.removeAll(true));
		#end
	}

	static function moveCameraToTop(camera:FlxCamera):Void
	{
		if (pointerCamera == null || camera == pointerCamera)
			return;
		if (FlxG.cameras.list.length == 0)
		{
			FlxG.signals.postStateSwitch.addOnce(() -> moveCameraToTop(null));
			return;
		}
		FlxG.cameras.list.remove(pointerCamera);
		if (FlxG.game.contains(pointerCamera.flashSprite))
			FlxG.game.removeChild(pointerCamera.flashSprite);
		@:privateAccess
		FlxG.game.addChildAt(pointerCamera.flashSprite, FlxG.game.getChildIndex(FlxG.game._inputContainer));
		FlxG.cameras.list.push(pointerCamera);
	}

	override public function draw():Void
	{
		if (ExternalInput.touchDisabled)
			return;
		super.draw();
	}

	override public function update(elapsed:Float):Void
	{
		super.update(elapsed);
		if (ExternalInput.touchDisabled)
		{
			removeAll(true);
			return;
		}

		#if FLX_TOUCH
		for (touch in FlxG.touches.list)
		{
			if (touch == null)
				continue;
			if (touch.justPressed)
				removeAll(true);

			var pointer = findPointer(touch.touchPointID);
			if (pointer == null)
			{
				pointer = recycle(TouchPointer);
				pointer.initialize(touch.touchPointID);
				add(pointer);
			}
			pointer.updateFromTouch(touch, pointerCamera);
		}

		for (pointer in members)
		{
			if (pointer == null || pointer.touchId == -2 || touchExists(pointer.touchId))
				continue;
			pointer.touchId = -2;
			pointer.alpha = 0.8;
			FlxTween.tween(pointer, {alpha: 0}, FlxG.random.float(0.8, 0.9), {
				ease: FlxEase.cubeIn,
				onComplete: (_) -> remove(pointer, true)
			});
		}
		#end
	}

	function findPointer(touchId:Int):TouchPointer
	{
		for (pointer in members)
			if (pointer != null && pointer.touchId == touchId)
				return pointer;
		return null;
	}

	function touchExists(touchId:Int):Bool
	{
		#if FLX_TOUCH
		for (touch in FlxG.touches.list)
			if (touch.touchPointID == touchId)
				return true;
		#end
		return false;
	}

	static function set_enabled(value:Bool):Bool
	{
		if (instance != null)
			instance.exists = instance.visible = instance.active = instance.alive = value;
		return enabled = value;
	}

	public function removeAll(skipTween:Bool = false):Void
	{
		for (pointer in members.copy())
		{
			if (pointer == null)
				continue;
			FlxTween.cancelTweensOf(pointer);
			if (skipTween)
			{
				remove(pointer, true);
				continue;
			}
			pointer.alpha = 0.8;
			FlxTween.tween(pointer, {alpha: 0}, FlxG.random.float(0.8, 1), {
				ease: FlxEase.quadIn,
				onComplete: (_) -> remove(pointer, true)
			});
		}
	}
}

class TouchPointer extends FlxSprite
{
	public static inline var IDLE_GRAPHIC:String = "mobile/cursor/michael";
	public static inline var MOVING_GRAPHIC:String = "mobile/cursor/kevin";

	public var touchId:Int = -1;

	var viewPoint:FlxPoint;
	var lastPosition:FlxPoint;
	var currentGraphic:String = null;

	public function new()
	{
		super();
		scrollFactor.set(0, 0);
		viewPoint = FlxPoint.get();
		lastPosition = FlxPoint.get();
	}

	public function initialize(touchId:Int):Void
	{
		this.touchId = touchId;
		alpha = 1;
		angle = 0;
		currentGraphic = null;
		setPointerGraphic(IDLE_GRAPHIC);
	}

	#if FLX_TOUCH
	public function updateFromTouch(touch:FlxTouch, camera:FlxCamera):Void
	{
		touch.getScreenPosition(camera, viewPoint);
		x = viewPoint.x - width / 2;
		y = viewPoint.y - height / 2;

		if (lastPosition.distanceTo(FlxPoint.weak(viewPoint.x, viewPoint.y)) > 3)
		{
			setPointerGraphic(MOVING_GRAPHIC);
			angle = FlxAngle.angleBetweenPoint(this, lastPosition, true);
		}
		else
		{
			setPointerGraphic(IDLE_GRAPHIC);
			angle = 0;
		}
		lastPosition.copyFrom(viewPoint);
	}
	#end

	function setPointerGraphic(key:String)
	{
		if (currentGraphic == key)
			return;
		currentGraphic = key;
		loadGraphic(Paths.image(key));
		color = 0xFF6666E1;
		blend = 'screen';
	}

	override public function destroy():Void
	{
		viewPoint.put();
		lastPosition.put();
		super.destroy();
	}
}
