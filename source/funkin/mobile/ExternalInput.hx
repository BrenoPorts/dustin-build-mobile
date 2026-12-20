package funkin.mobile;

import flixel.FlxG;

class ExternalInput
{
	public static inline var POLL_INTERVAL:Float = 0.5;

	public static var connected(get, never):Bool;
	public static var touchDisabled(get, never):Bool;

	static var keyboardUsed:Bool = false;
	static var initialized:Bool = false;
	static var cached:Bool = false;
	static var pollTimer:Float = 0;

	public static function init()
	{
		if (initialized)
			return;
		initialized = true;
		refresh();
		FlxG.signals.postUpdate.add(onPostUpdate);
		#if FLX_GAMEPAD
		FlxG.gamepads.deviceConnected.add((_) -> refresh());
		FlxG.gamepads.deviceDisconnected.add((_) -> refresh());
		#end
	}

	static function onPostUpdate()
	{
		#if (ios && FLX_KEYBOARD)
		if (!keyboardUsed && FlxG.keys.justPressed.ANY)
		{
			keyboardUsed = true;
			refresh();
		}
		#end
		pollTimer -= FlxG.elapsed;
		if (pollTimer <= 0)
			refresh();
	}

	public static function refresh()
	{
		pollTimer = POLL_INTERVAL;
		cached = hasGamepad() || hasKeyboard();
	}

	public static function hasGamepad():Bool
	{
		#if FLX_GAMEPAD
		return FlxG.gamepads.numActiveGamepads > 0;
		#else
		return false;
		#end
	}

	public static function hasKeyboard():Bool
	{
		#if android
		try
		{
			return androidmanager.view.Input.physicalKeyboard;
		}
		catch (_:Dynamic)
		{
			return false;
		}
		#elseif ios
		return keyboardUsed;
		#elseif mobile
		return false;
		#else
		return true;
		#end
	}

	static function get_connected():Bool
	{
		if (!initialized)
			refresh();
		return cached;
	}

	static function get_touchDisabled():Bool
		return #if mobile connected #else false #end;
}
