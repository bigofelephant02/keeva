#include "../core/ui.h"
#include <chrono>
#include <cstdio>
using namespace lightui;
int main(){App app;app.setRoot(sampleTree());constexpr int runs=1000;auto start=std::chrono::steady_clock::now();size_t nodes=0;for(int i=0;i<runs;i++){const auto& s=app.layout({720,680,2,1,{}});nodes+=s.boxes.size();app.dispatch({EventType::Scroll,0,0,1});}auto end=std::chrono::steady_clock::now();double ms=std::chrono::duration<double,std::milli>(end-start).count();std::printf("%d layout+scroll iterations: %.2f ms total, %.3f ms/iteration, %zu visible nodes average\n",runs,ms,ms/runs,nodes/runs);}
