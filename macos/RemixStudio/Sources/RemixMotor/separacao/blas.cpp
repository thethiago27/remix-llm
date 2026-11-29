// Fica fora de separacao.cpp porque os protótipos de BLAS do Accelerate e os do Eigen (EIGEN_USE_BLAS) não convivem na mesma unidade.
#include <Accelerate/Accelerate.h>

#include "separacao/separacao.hpp"

namespace remix::separacao {

void ajustarThreadsDoBLAS(bool multithread) {
    BLASSetThreading(multithread ? BLAS_THREADING_MULTI_THREADED : BLAS_THREADING_SINGLE_THREADED);  // vale só para a thread que chama
}

}  // namespace remix::separacao
