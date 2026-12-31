package net.potafree.shinphony

import android.app.Activity
import android.os.Bundle
import android.view.ViewGroup
import android.widget.FrameLayout
import net.potafree.shinphony.native.terminalgl.TerminalSurfaceHost

class TerminalGlTestActivity : Activity() {
    lateinit var terminalHost: TerminalSurfaceHost
        private set

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val container = FrameLayout(this)
        terminalHost = TerminalSurfaceHost(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }
        container.addView(terminalHost)
        setContentView(container)
    }

    override fun onResume() {
        super.onResume()
        terminalHost.setPaused(false)
    }

    override fun onPause() {
        terminalHost.setPaused(true)
        super.onPause()
    }

    override fun onDestroy() {
        terminalHost.release()
        super.onDestroy()
    }
}
