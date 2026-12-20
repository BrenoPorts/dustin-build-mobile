package funkin.backend.system.video;

#if VIDEO_CUTSCENES
import haxe.io.Bytes;
import hxvlc.util.Location;

class VideoSource
{
	public static function resolve(location:Location):Location
	{
		#if mobile
		if (location == null || !(location is String))
			return location;
		var path:String = cast location;
		if (path.length == 0 || path.indexOf("://") >= 0)
			return location;
		#if sys
		if (sys.FileSystem.exists(path))
			return location;
		#end
		var bytes:Bytes = null;
		try
		{
			if (openfl.utils.Assets.exists(path))
				bytes = openfl.utils.Assets.getBytes(path);
		}
		catch (e:Dynamic) {}
		if (bytes == null)
		{
			try
			{
				var limeBytes = lime.utils.Bytes.fromFile(path);
				if (limeBytes != null)
					bytes = limeBytes;
			}
			catch (e:Dynamic) {}
		}
		if (bytes != null && bytes.length > 0)
			return bytes;
		#end
		return location;
	}
}
#end
