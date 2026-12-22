// Test builds only: renders a project file without the editor, so a frame can be compared with the iPhone's.
//   adb root; adb push p.json /data/data/cz.krechler.bombocut/files/probe/  (media into files/Media)
//   adb shell am start -n cz.krechler.bombocut/.debug.RenderProbe --es project p.json [--ei short 720] [--ef fps 30]
// The video ends up next to the project as p.mp4, the log says "RenderProbe done". Not exported: only a rooted shell starts it.
package cz.krechler.bombocut.debug

import android.app.Activity
import android.os.Bundle
import android.util.Log
import cz.krechler.bombocut.engine.ExportSettings
import cz.krechler.bombocut.engine.Exporter
import cz.krechler.bombocut.engine.SubjectMasks
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

class RenderProbe : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        cz.krechler.bombocut.app.prepareEngines(applicationContext)
        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val names = intent.getStringExtra("project")?.split(",") ?: return finish()
        val short = intent.getIntExtra("short", 720)
        val fps = intent.getFloatExtra("fps", 30f).toDouble()
        MainScope().launch {
            for (name in names) {
                val dir = File(Paths.docs, "probe").apply { mkdirs() }
                val p = BomboJson.decodeFromString(Project.serializer(), withContext(Dispatchers.IO) { File(dir, name).readText() })
                val (w, h) = p.canvas.size(short)
                val t0 = System.currentTimeMillis()
                val r = runCatching { Exporter.render(this@RenderProbe, p, ExportSettings(w, h, fps, 12.0, false, hdr = intent.getBooleanExtra("hdr", false))) {} }
                val out = r.getOrNull()
                if (out is Exporter.Result.Saved) {
                    withContext(Dispatchers.IO) { out.file.copyTo(File(dir, name.removeSuffix(".json") + ".mp4"), overwrite = true); out.file.delete() }
                    Log.i("RenderProbe", "done $name ${w}x$h in ${System.currentTimeMillis() - t0} ms, masks ${SubjectMasks.made}")
                } else Log.e("RenderProbe", "failed $name: ${(out as? Exporter.Result.Failed)?.message} ${r.exceptionOrNull()?.stackTraceToString() ?: ""}")
            }
            Log.i("RenderProbe", "all done")
            finish()
        }
    }
}
