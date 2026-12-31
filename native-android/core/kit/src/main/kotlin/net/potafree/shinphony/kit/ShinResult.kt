package net.potafree.shinphony.kit

sealed interface ShinResult<out T> {
    data class Success<T>(val value: T) : ShinResult<T>
    data class Failure(val cause: Throwable) : ShinResult<Nothing>

    fun <R> map(transform: (T) -> R): ShinResult<R> = when (this) {
        is Success -> Success(transform(value))
        is Failure -> this
    }
}
