package funkin.backend.system.video;

#if VIDEO_CUTSCENES
import hxvlc.flixel.FlxVideoSprite;
import hxvlc.util.Location;

@:keep
class FunkinVideoSprite extends FlxVideoSprite
{
	public override function load(location:Location, ?options:Array<String>):Bool
		return super.load(VideoSource.resolve(location), options);
}
#end
