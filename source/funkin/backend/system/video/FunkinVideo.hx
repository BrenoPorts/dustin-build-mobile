package funkin.backend.system.video;

#if VIDEO_CUTSCENES
import hxvlc.openfl.Video;
import hxvlc.util.Location;

@:keep
class FunkinVideo extends Video
{
	var focus:VideoFocus = new VideoFocus();

	public override function load(location:Location, ?options:Array<String>):Bool
	{
		var loaded = super.load(VideoSource.resolve(location), options);
		focus.attach(this);
		return loaded;
	}

	public override function dispose():Void
	{
		focus.detach();
		super.dispose();
	}
}
#end
