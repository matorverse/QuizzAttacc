import React from 'react'

interface ErrorBoundaryState {
    hasError: boolean
    message: string
}

export default class ErrorBoundary extends React.Component<
    { children: React.ReactNode },
    ErrorBoundaryState
> {
    constructor(props: { children: React.ReactNode }) {
        super(props)
        this.state = { hasError: false, message: '' }
    }

    static getDerivedStateFromError(error: Error): ErrorBoundaryState {
        return {
            hasError: true,
            message: error?.message || 'An unexpected tavern mishap occurred.',
        }
    }

    componentDidCatch(error: Error, info: React.ErrorInfo): void {
        console.error('Unhandled application error:', error, info)
    }

    private handleReturnHome = () => {
        this.setState({ hasError: false, message: '' })
        window.location.href = '/'
    }

    render() {
        if (this.state.hasError) {
            return (
                <div className="min-h-[100dvh] bg-wood-darker text-parchment flex items-center justify-center p-4">
                    <div className="card-parchment max-w-md w-full text-center space-y-5">
                        <div className="text-5xl">🕯️</div>
                        <h1 className="text-2xl font-serif font-bold text-burgundy">Table Interrupted</h1>
                        <p className="text-sm font-body text-parchment-muted leading-relaxed">
                            {this.state.message}
                        </p>
                        <button
                            type="button"
                            onClick={this.handleReturnHome}
                            className="btn-primary w-full"
                        >
                            Return to Tavern Hall
                        </button>
                    </div>
                </div>
            )
        }

        return this.props.children
    }
}
