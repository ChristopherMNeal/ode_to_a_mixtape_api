# frozen_string_literal: true

require_relative 'routes/api'

Rails.application.routes.draw do
  ApiRoutes.draw(self)
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get 'up' => 'rails/health#show', as: :rails_health_check

  root 'playlists#index'
  resources :playlists, only: :show do
    post :play, on: :member
  end
end
