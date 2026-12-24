package funkin.mobile;

import flixel.FlxCamera;
import flixel.FlxG;
import flixel.FlxSprite;
import flixel.group.FlxGroup.FlxTypedGroup;
import funkin.backend.assets.Paths;
import funkin.backend.utils.ScreenUtil;

class UndertalePad extends FlxTypedGroup<FlxSprite>
{
	public static inline var PIXEL_SCALE:Float = 5;
	public static inline var MARGIN:Float = 40;
	public static inline var DEADZONE:Float = 0.18;
	public static inline var FULL_TILT:Float = 0.65;
	public static inline var FADE_SPEED:Float = 6;

	public var axisX(default, null):Float = 0;
	public var axisY(default, null):Float = 0;
	public var pressedZ(default, null):Bool = false;
	public var justPressedZ(default, null):Bool = false;
	public var enabledZ:Bool = true;
	public var shown(default, null):Bool = false;

	public var padCamera:FlxCamera;

	var stick:FlxSprite;
	var knob:FlxSprite;
	var buttonZ:FlxSprite;
	var buttonZPressed:FlxSprite;

	var stickTouch:Int = -1;
	var restX:Float = 0;
	var restY:Float = 0;
	var centerX:Float = 0;
	var centerY:Float = 0;
	var radius:Float = 1;
	var fade:Float = 0;

	public function new()
	{
		super();
		padCamera = new FlxCamera();
		padCamera.bgColor = 0;
		FlxG.cameras.add(padCamera, false);
		cameras = [padCamera];

		stick = createSprite('undertaleStick');
		knob = createSprite('undertaleKnob');
		buttonZ = createSprite('undertaleZ');
		buttonZPressed = createSprite('undertaleZPressed');
		radius = stick.width / 2;

		layout();
		visible = false;
		FlxG.signals.preUpdate.add(onPreUpdate);
	}

	function createSprite(name:String):FlxSprite
	{
		var sprite = new FlxSprite().loadGraphic(Paths.image('mobile/$name'));
		sprite.scale.set(PIXEL_SCALE, PIXEL_SCALE);
		sprite.updateHitbox();
		sprite.scrollFactor.set();
		sprite.antialiasing = false;
		add(sprite);
		return sprite;
	}

	function layout()
	{
		padCamera.setSize(FlxG.width, FlxG.height);
		restX = MARGIN + ScreenUtil.safeLeft + radius;
		restY = FlxG.height - MARGIN - radius;
		buttonZ.x = FlxG.width - MARGIN - ScreenUtil.safeRight - buttonZ.width;
		buttonZ.y = FlxG.height - MARGIN - radius - buttonZ.height / 2;
		buttonZPressed.setPosition(buttonZ.x, buttonZ.y);
		if (stickTouch == -1)
			releaseStick();
	}

	public function show()
	{
		shown = true;
		layout();
		if (Hitbox.instance != null)
			Hitbox.instance.enabled = false;
	}

	public function hide()
	{
		shown = false;
		releaseAll();
		if (Hitbox.instance != null)
			Hitbox.instance.enabled = true;
	}

	function releaseStick()
	{
		stickTouch = -1;
		axisX = axisY = 0;
		centerX = restX;
		centerY = restY;
		placeStick(0, 0);
	}

	function releaseAll()
	{
		releaseStick();
		pressedZ = justPressedZ = false;
	}

	function placeStick(offsetX:Float, offsetY:Float)
	{
		stick.setPosition(centerX - stick.width / 2, centerY - stick.height / 2);
		knob.setPosition(centerX + offsetX - knob.width / 2, centerY + offsetY - knob.height / 2);
	}

	function moveStick(x:Float, y:Float)
	{
		var dx = x - centerX;
		var dy = y - centerY;
		var distance = Math.sqrt(dx * dx + dy * dy);
		if (distance > radius)
		{
			dx *= radius / distance;
			dy *= radius / distance;
			distance = radius;
		}
		placeStick(dx, dy);

		var tilt = distance / radius;
		if (tilt < DEADZONE)
		{
			axisX = axisY = 0;
			return;
		}
		var strength = Math.min(1, (tilt - DEADZONE) / (FULL_TILT - DEADZONE));
		var longest = Math.max(Math.abs(dx), Math.abs(dy));
		axisX = dx / longest * strength;
		axisY = dy / longest * strength;
	}

	function beginStick(id:Int, x:Float, y:Float)
	{
		stickTouch = id;
		var dx = x - restX;
		var dy = y - restY;
		if (dx * dx + dy * dy > radius * radius)
		{
			centerX = Math.max(radius, x);
			centerY = Math.min(FlxG.height - radius, Math.max(radius, y));
		}
	}

	function onPreUpdate()
	{
		justPressedZ = false;
		if (!exists)
			return;

		var usable = shown && !ExternalInput.touchDisabled && FlxG.state != null && FlxG.state.subState == null;
		if (!usable)
		{
			if (stickTouch != -1 || pressedZ)
				releaseAll();
			if (!shown || ExternalInput.touchDisabled)
				return;
			visible = false;
			return;
		}

		var stickFound = false;
		var touchedZ = false;
		#if FLX_TOUCH
		for (touch in FlxG.touches.list)
		{
			if (!touch.pressed && !touch.justPressed)
				continue;
			var x = TouchUtil.gameXOf(touch);
			var y = TouchUtil.gameYOf(touch);
			var id = touch.touchPointID;
			if (touch.justPressed && stickTouch == -1 && x < FlxG.width / 2)
				beginStick(id, x, y);
			if (id == stickTouch)
			{
				stickFound = true;
				moveStick(x, y);
			}
			else if (x >= FlxG.width / 2 && y >= FlxG.height * 0.35)
			{
				touchedZ = true;
				if (touch.justPressed)
					justPressedZ = true;
			}
		}
		#end
		if (stickTouch != -1 && !stickFound)
			releaseStick();
		pressedZ = touchedZ;
		if (!enabledZ)
			justPressedZ = false;
	}

	override function update(elapsed:Float)
	{
		super.update(elapsed);
		var target = shown && !ExternalInput.touchDisabled ? 1 : 0;
		if (fade < target)
			fade = Math.min(target, fade + elapsed * FADE_SPEED);
		else if (fade > target)
			fade = Math.max(target, fade - elapsed * FADE_SPEED);

		visible = fade > 0;
		stick.alpha = fade * (stickTouch != -1 ? 0.8 : 0.55);
		knob.alpha = fade * 0.9;
		buttonZ.visible = !pressedZ || !enabledZ;
		buttonZPressed.visible = !buttonZ.visible;
		buttonZ.alpha = fade * (enabledZ ? 0.85 : 0.25);
		buttonZPressed.alpha = fade * 0.9;
	}

	override function destroy()
	{
		FlxG.signals.preUpdate.remove(onPreUpdate);
		if (shown && Hitbox.instance != null)
			Hitbox.instance.enabled = true;
		shown = false;
		if (padCamera != null && FlxG.cameras.list.contains(padCamera))
			FlxG.cameras.remove(padCamera);
		padCamera = null;
		super.destroy();
	}
}
