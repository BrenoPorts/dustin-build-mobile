package funkin.backend.system.video;

#if VIDEO_CUTSCENES
import hxvlc.openfl.Video;
import openfl.Lib;

class VideoFocus
{
	var video:Video;
	var pausedByFocus:Bool = false;
	var attached:Bool = false;

	public function new() {}

	public function attach(video:Video):Void
	{
		detach();
		this.video = video;
		var window = Lib.application != null ? Lib.application.window : null;
		if (video == null || window == null)
			return;
		window.onActivate.remove(video.resume);
		window.onDeactivate.remove(video.pause);
		window.onActivate.add(onActivate);
		window.onDeactivate.add(onDeactivate);
		attached = true;
	}

	public function detach():Void
	{
		var window = Lib.application != null ? Lib.application.window : null;
		if (attached && window != null)
		{
			window.onActivate.remove(onActivate);
			window.onDeactivate.remove(onDeactivate);
		}
		attached = false;
		pausedByFocus = false;
		video = null;
	}

	function onDeactivate():Void
	{
		if (video == null || !video.isPlaying)
			return;
		pausedByFocus = true;
		video.pause();
	}

	function onActivate():Void
	{
		if (video == null || !pausedByFocus)
			return;
		pausedByFocus = false;
		video.resume();
	}
}
#end
