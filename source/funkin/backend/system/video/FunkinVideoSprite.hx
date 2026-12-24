package funkin.backend.system.video;

#if VIDEO_CUTSCENES
import hxvlc.flixel.FlxVideoSprite;
import hxvlc.util.Location;

@:keep
class FunkinVideoSprite extends FlxVideoSprite
{
	var focus:VideoFocus = new VideoFocus();

	public override function load(location:Location, ?options:Array<String>):Bool
	{
		var loaded = super.load(VideoSource.resolve(location), options);
		focus.attach(bitmap);
		return loaded;
	}

	public override function destroy():Void
	{
		focus.detach();
		super.destroy();
	}
}
#end
