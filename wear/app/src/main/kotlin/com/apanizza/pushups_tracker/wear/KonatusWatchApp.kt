package com.apanizza.pushups_tracker.wear

import android.app.Application
import android.content.Context

class KonatusWatchApp : Application() {
    lateinit var graph: AppGraph
        private set

    override fun onCreate() {
        super.onCreate()
        graph = AppGraph(this)
        graph.bootstrap()
    }
}

val Context.graph: AppGraph get() = (applicationContext as KonatusWatchApp).graph
