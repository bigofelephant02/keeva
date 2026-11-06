package dev.lightui.sample

import android.app.Activity
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import android.view.MotionEvent
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.WindowInsets
import android.widget.EditText
import android.widget.FrameLayout

class MainActivity : Activity(), SurfaceHolder.Callback {
  companion object { init { System.loadLibrary("lightui") } }
  private external fun nativeSurface(surface: android.view.Surface?, width: Int, height: Int, density: Float)
  private external fun nativeFrame()
  private external fun nativeFontPath(path: String)
  private external fun nativeBenchmarkMode()
  private external fun nativeEvent(type: Int, x: Float, y: Float, dy: Float, key: Int)
  private external fun nativeInputRect(): FloatArray
  private external fun nativeRelease()
  private lateinit var surfaceView: SurfaceView
  private lateinit var input: EditText
  private lateinit var renderThread: HandlerThread
  private lateinit var render: Handler
  private val density by lazy { resources.displayMetrics.density }
  private var benchStarted=false
  private var downY=0f
  private var lastY=0f
  private var dragging=false
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    renderThread=HandlerThread("lightui.render").also { it.start() }
    render=Handler(renderThread.looper)
    val fontFile=java.io.File(cacheDir,"HarmonyOS_SansSC_Regular.ttf")
    if(!fontFile.exists()) assets.open("fonts/HarmonyOS_SansSC_Regular.ttf").use { source -> fontFile.outputStream().use { source.copyTo(it) } }
    val markFile=java.io.File(cacheDir,"keeplune-mark.png")
    if(!markFile.exists()) assets.open("keeplune-mark.png").use { source -> markFile.outputStream().use { source.copyTo(it) } }
    render.post { nativeFontPath(fontFile.absolutePath) }
    val root=FrameLayout(this)
    surfaceView=SurfaceView(this)
    input=EditText(this).apply { hint="Native input";isSingleLine=true;visibility=android.view.View.GONE }
    root.addView(surfaceView,FrameLayout.LayoutParams(-1,-1))
    root.addView(input,FrameLayout.LayoutParams(100,48))
    setContentView(root)
    if(android.os.Build.VERSION.SDK_INT>=30) root.setOnApplyWindowInsetsListener { view,insets ->
      val bars=insets.getInsets(WindowInsets.Type.systemBars())
      view.setPadding(bars.left,bars.top,bars.right,bars.bottom)
      insets
    }
    if(intent.getBooleanExtra("benchmark",false)) render.post { nativeBenchmarkMode() }
    surfaceView.holder.addCallback(this)
    surfaceView.setOnTouchListener { _,e ->
      val x=e.x;val y=e.y
      when(e.actionMasked){
        MotionEvent.ACTION_DOWN->{downY=y;lastY=y;dragging=false;render.post { nativeEvent(0,x,y,0f,0);nativeFrame() }}
        MotionEvent.ACTION_MOVE->{
          if(!dragging && kotlin.math.abs(y-downY)>8*density){dragging=true;render.post { nativeEvent(2,x,y,0f,0) }}
          if(dragging){val delta=(lastY-y)/density;render.post { nativeEvent(3,x,y,delta,0);nativeFrame() }}
          else render.post { nativeEvent(6,x,y,0f,0);nativeFrame() }
          lastY=y
        }
        MotionEvent.ACTION_UP->{val type=if(dragging)2 else 1;render.post { nativeEvent(type,x,y,0f,0);nativeFrame() };dragging=false}
        MotionEvent.ACTION_CANCEL->{render.post { nativeEvent(2,x,y,0f,0);nativeFrame() };dragging=false}
      }
      true
    }
    surfaceView.setOnGenericMotionListener { _,e -> if(e.actionMasked==MotionEvent.ACTION_SCROLL){val delta=-e.getAxisValue(MotionEvent.AXIS_VSCROLL)*40f;render.post { nativeEvent(3,0f,0f,delta,0);nativeFrame() };true}else false }
  }
  override fun surfaceCreated(holder: SurfaceHolder) { surfaceChanged(holder,0,surfaceView.width,surfaceView.height) }
  override fun surfaceChanged(holder: SurfaceHolder,format: Int,width: Int,height: Int) {
    val surface=holder.surface
    render.post {
      nativeSurface(surface,width,height,density)
      val r=nativeInputRect()
      runOnUiThread { if(!isFinishing){val p=input.layoutParams as FrameLayout.LayoutParams;p.width=(r[2]*density).toInt();p.height=(r[3]*density).toInt();p.leftMargin=(r[0]*density).toInt();p.topMargin=(r[1]*density).toInt();input.layoutParams=p} }
      nativeFrame()
      if(intent.getBooleanExtra("benchmark",false)&&!benchStarted){benchStarted=true;startBenchmark()}
    }
  }
  private fun startBenchmark(){
    val samples=ArrayList<Double>(480)
    var step=0
    val tick=object:Runnable{override fun run(){
      val start=System.nanoTime()
      nativeEvent(3,0f,0f,4000f/480,0)
      nativeFrame()
      samples.add((System.nanoTime()-start)/1_000_000.0)
      step++
      if(step<480)render.postDelayed(this,16)
      else{samples.sort();Log.i("LightUI","BENCH frames=${samples.size} call_p95_ms=${samples[(samples.size*.95).toInt()]} call_p99_ms=${samples[(samples.size*.99).toInt()]}")}
    }}
    render.post(tick)
  }
  override fun surfaceDestroyed(holder: SurfaceHolder) { render.post { nativeSurface(null,0,0,density) } }
  override fun onDestroy() { render.post { nativeRelease();renderThread.quitSafely() };super.onDestroy() }
}
