package funkin.mobile;

import flixel.FlxCamera;
import flixel.FlxG;
import flixel.FlxSprite;
import flixel.math.FlxPoint;
import funkin.backend.assets.Paths;

class MobileButton extends FlxSprite
{
	public static var instances:Array<MobileButton> = [];

	public var animPrefix:String;
	public var onPress:Void->Void = null;
	public var enabled:Bool = true;
	public static var touchPadding:Float = 16;

	public var justPressed(get, never):Bool;

	var isStatic:Bool = false;
	var baseScale:Float = 1;
	var pressTimer:Float = 0;

	var lastCheckedFrame:Int = -1;
	var lastResult:Bool = false;

	static var frameCounter:Int = 0;
	static var frameCounterReady:Bool = false;

	public function new(x:Float = 0, y:Float = 0, image:String, animPrefix:String, scale:Float = 1)
	{
		super(x, y);

		if (!frameCounterReady)
		{
			frameCounterReady = true;
			FlxG.signals.preUpdate.add(() -> frameCounter++);
		}

		this.animPrefix = animPrefix;
		baseScale = scale;
		if (openfl.utils.Assets.exists(Paths.file('images/$image.xml')))
		{
			frames = Paths.getFrames(image);
			animation.addByIndices('idle', animPrefix, [0], "", 24, false);
			animation.addByPrefix('press', animPrefix, 24, false);
			animation.play('idle');
			animation.onFinish.add(onAnimationFinish);
		}
		else
		{
			isStatic = true;
			loadGraphic(Paths.image(image));
		}

		this.scale.set(scale, scale);
		updateHitbox();
		scrollFactor.set();
		antialiasing = true;

		instances.push(this);
	}

	public static function createBack(?camera:FlxCamera):MobileButton
	{
		var button = new MobileButton(0, 0, 'mobile/backButton', 'back', 0.65);
		button.x = FlxG.width - button.width - 10;
		button.y = FlxG.height - button.height - 10;
		if (camera != null)
			button.cameras = [camera];
		return button;
	}

	public static function createMods(?camera:FlxCamera):MobileButton
	{
		var button = new MobileButton(0, 0, 'mobile/modsButton', 'mods', 0.65);
		button.x = 10 + funkin.backend.utils.ScreenUtil.safeLeft;
		button.y = 10 + funkin.backend.utils.ScreenUtil.safeTop;
		if (camera != null)
			button.cameras = [camera];
		return button;
	}

	public static function getPauseFactor():Float
		return Math.min(1, FlxG.initialHeight / 720);

	public static function createPause(?camera:FlxCamera):MobileButton
	{
		var factor = getPauseFactor();
		var button = new MobileButton(0, 0, 'mobile/pauseButton', 'pause', 0.8 * factor);
		button.x = FlxG.width - button.width - 35 * factor;
		button.y = 35 * factor;
		if (camera != null)
			button.cameras = [camera];
		return button;
	}

	public static function isBlocking():Bool
	{
		for (button in instances)
			if (button.isTouched(false))
				return true;
		return false;
	}

	public function isTouched(justPressedOnly:Bool = true):Bool
	{
		if (!enabled || !exists || !alive || !visible || ExternalInput.touchDisabled)
			return false;

		var camera = this.camera;
		var point = FlxPoint.get();
		var result = false;

		#if FLX_TOUCH
		for (touch in FlxG.touches.list)
		{
			if ((justPressedOnly ? touch.justPressed : touch.pressed || touch.justReleased) && touchHits(touch.getWorldPosition(camera, point), camera))
			{
				result = true;
				break;
			}
		}
		#end

		#if FLX_MOUSE
		if (!result && (justPressedOnly ? FlxG.mouse.justPressed : FlxG.mouse.pressed || FlxG.mouse.justReleased))
			result = touchHits(FlxG.mouse.getWorldPosition(camera, point), camera);
		#end

		point.put();
		return result;
	}

	public function containsScreenPoint(x:Float, y:Float):Bool
	{
		if (!enabled || !exists || !alive || !visible || ExternalInput.touchDisabled)
			return false;
		return x >= this.x - touchPadding && x <= this.x + width + touchPadding && y >= this.y - touchPadding && y <= this.y + height + touchPadding;
	}

	public function touchHits(point:FlxPoint, camera:FlxCamera):Bool
	{
		if (ExternalInput.touchDisabled)
			return false;
		var screen = getScreenPosition(null, camera);
		var px = point.x - camera.scroll.x;
		var py = point.y - camera.scroll.y;
		var result = px >= screen.x - touchPadding && px <= screen.x + width + touchPadding && py >= screen.y - touchPadding && py <= screen.y + height + touchPadding;
		screen.put();
		return result;
	}

	override function update(elapsed:Float)
	{
		super.update(elapsed);

		if (justPressed)
		{
			if (isStatic)
				pressTimer = 0.15;
			else
				animation.play('press', true);
			if (onPress != null)
				onPress();
		}

		if (isStatic)
		{
			if (pressTimer > 0)
				pressTimer -= elapsed;
			var target = pressTimer > 0 ? baseScale * 0.9 : baseScale;
			scale.x = scale.y = scale.x + (target - scale.x) * Math.min(1, elapsed * 20);
		}
	}

	override function draw()
	{
		if (ExternalInput.touchDisabled)
			return;
		super.draw();
	}

	function get_justPressed():Bool
	{
		if (lastCheckedFrame != frameCounter)
		{
			lastCheckedFrame = frameCounter;
			lastResult = isTouched(true);
		}
		return lastResult;
	}

	function onAnimationFinish(name:String)
	{
		if (name == 'press')
			animation.play('idle');
	}

	override function destroy()
	{
		instances.remove(this);
		onPress = null;
		super.destroy();
	}
}
