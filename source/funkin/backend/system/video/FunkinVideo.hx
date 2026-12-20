package funkin.backend.system.video;

#if VIDEO_CUTSCENES
import hxvlc.openfl.Video;
import hxvlc.util.Location;

@:keep
class FunkinVideo extends Video
{
	public override function load(location:Location, ?options:Array<String>):Bool
		return super.load(VideoSource.resolve(location), options);
}
#end
