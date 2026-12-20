package funkin.backend.utils;

import haxe.io.Path;
#if sys
import sys.FileSystem;
#end

class StorageUtil
{
	public static final LOGS_FOLDER:String = "logs";
	public static final CRASH_FOLDER:String = "crash";

	public static var storageDirectory(get, never):String;

	static var _storageDirectory:String = null;

	static function get_storageDirectory():String
	{
		if (_storageDirectory == null)
			_storageDirectory = findStorageDirectory();
		return _storageDirectory;
	}

	static function findStorageDirectory():String
	{
		#if mobile
		return Path.addTrailingSlash(lime.system.System.applicationStorageDirectory);
		#elseif sys
		return Path.addTrailingSlash(Sys.getCwd());
		#else
		return "";
		#end
	}

	public static function init()
	{
		#if (sys && (mobile || switch))
		var path = storageDirectory;
		createDirectory(path);
		Sys.setCwd(path);
		createDirectory(path + LOGS_FOLDER);
		createDirectory(path + CRASH_FOLDER);
		#end
	}

	public static function createDirectory(path:String):Bool
	{
		#if sys
		try
		{
			if (path == null || path.length == 0)
				return false;
			if (!FileSystem.exists(path))
				FileSystem.createDirectory(path);
			return true;
		}
		catch (e:Dynamic) {}
		#end
		return false;
	}
}
