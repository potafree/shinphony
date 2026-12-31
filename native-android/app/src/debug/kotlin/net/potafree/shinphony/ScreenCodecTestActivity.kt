package net.potafree.shinphony

import android.app.Activity
import android.os.Bundle
import android.view.ViewGroup
import android.widget.FrameLayout
import net.potafree.shinphony.native.screencodec.ScreenSurfaceHost

class ScreenCodecTestActivity : Activity() {
    lateinit var screenHost: ScreenSurfaceHost
        private set

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val container = FrameLayout(this)
        screenHost = ScreenSurfaceHost(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }
        container.addView(screenHost)
        setContentView(container)
    }

    override fun onResume() {
        super.onResume()
        screenHost.setPaused(false)
    }

    override fun onPause() {
        screenHost.setPaused(true)
        super.onPause()
    }

    override fun onDestroy() {
        screenHost.release()
        super.onDestroy()
    }
}
